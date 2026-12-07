#!/usr/bin/env bash
# Reports which pinned images have moved on upstream.
#
# "Verify tags before deployment" was a convention nobody could act on without
# opening a dozen registry pages. This does it: every image in stacks/ is
# looked up, and anything newer is printed. It changes nothing:
# bumping a tag is a decision, not a chore.
#
# Three ways a pin used to read as "current" while it was not, each now a line
# of its own: a pin whose repository stopped publishing (mvance/unbound, which
# was also amd64-only. Every stacks/ image must publish linux/arm64, because
# that is the Pi). A pin whose upstream changed its tag shape (the socket
# proxy's 0.3, a year behind v0.5.0), found by comparing across shapes, and a
# registry that could not be asked, which is counted rather than passed over.
#
# A '!' marks a candidate whose leading version component differs from the pin.
# Those are not drop-in: wg-easy 14 to 15 replaced its environment
# configuration, and a Postgres major is a migration once there is data.
#
#   check-tags.sh                 every pin, as above
#   check-tags.sh --min-age DAYS  a newer release counts only once it was
#                                 published DAYS days ago or more, by its
#                                 registry's date. A younger one is reported
#                                 as waiting (~) and not counted
#   check-tags.sh --json          one JSON document on stdout and nothing else,
#                                 for the admin dashboard's Updates group
#                                 (scripts/updates-summary.sh), exit 0
set -uo pipefail

usage() {
  echo "Usage: $0 [--json] [--min-age DAYS]" >&2
  exit 2
}
JSON=0
MIN_AGE=0
while (($#)); do
  case "$1" in
    --json) JSON=1 ;;
    --min-age)
      [[ "${2:-}" =~ ^[0-9]+$ ]] || usage
      MIN_AGE="$2"
      shift
      ;;
    *) usage ;;
  esac
  shift
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1

command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }

# The whole value, not \S+: a guarded tag like ${VAR:?message with spaces}
# would otherwise be truncated at the first space, losing its closing brace and
# becoming permanently unresolvable, and therefore permanently unchecked.
# The file is kept beside the image: stacks/ runs on the Pi, so every image
# there must publish linux/arm64. Each VM's images are its own repository's,
# the media VM's, the apps VM's or the personal VM's, which checks them
# with a check-tags.sh of its own.
# An image built here (images/, gw-<service>:<tag> in its stack) is checked by
# the release its Dockerfile's upstream stage builds from, which validate.sh
# holds its tag to. It runs on the Pi like the rest, and so does the scripts'
# throwaway container, whose image scripts/lib.sh names.
{
  grep -rHE '^[[:space:]]+image:[[:space:]]*' stacks/*.yaml |
    sed -E 's/:[[:space:]]*image:[[:space:]]*/\t/; s/[[:space:]]+$//' |
    grep -vE $'\tgw-[a-z0-9-]+:'
  for f in images/*/Dockerfile; do
    [[ -f "${f}" ]] && sed -nE "s#^FROM[[:space:]]+([^[:space:]]+)[[:space:]]+AS[[:space:]]+upstream[[:space:]]*\$#${f}\t\1#p" "${f}"
  done
  sed -nE 's#^HELPER_IMAGE=([^[:space:]]+)$#scripts/lib.sh\t\1#p' scripts/lib.sh
} |
  sort -u |
CT_JSON="${JSON}" CT_MIN_AGE="${MIN_AGE}" python3 -c '
import datetime, json, os, re, sys, urllib.error, urllib.request

TIMEOUT = 25
PAGES = 3
JSON = os.environ.get("CT_JSON") == "1"
MIN_AGE = int(os.environ.get("CT_MIN_AGE") or 0)
NOW = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
# A pin whose newer releases are all younger than MIN_AGE days is waiting. To
# find one old enough they are dated newest first, asking for at most this many
# dates a pin. One the tag listing already holds costs none.
LOOKUPS = 10
PINS = []
WAITING = []
ACCEPT = ", ".join((
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json"))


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


def short(repo):
    """The name the dashboard shows: the image, or its publisher where the
    image name says nothing (goauthentik/server)."""
    parts = repo.split("/")
    return parts[-2] if parts[-1] in ("server", "app", "web") and len(parts) > 1 else parts[-1]


def record(name, ref, pin, status, candidate=None, published=None, major=False, note=""):
    PINS.append({"name": name, "ref": ref, "pin": pin, "status": status, "candidate": candidate,
                 "published": iso(published), "major": major, "note": note})


def choose(newer, date_of, known=lambda cand: None):
    """The update among newer releases, newest first: with --min-age, the
    newest published long enough ago. A date the tag listing already holds is
    taken from it, and any other is asked for, LOOKUPS times a pin at most. A
    release that cannot be dated is never taken for one old enough."""
    if not MIN_AGE:
        return "update", newer[0], None, ""
    first, asked = None, 0
    for cand in newer:
        when = known(cand)
        if when is None:
            if asked == LOOKUPS:
                return "unverified", cand, None, "%d releases dated, none %d days old, and more to date" % (
                    asked, MIN_AGE)
            asked += 1
            try:
                when = date_of(cand)
            except Exception as exc:               # noqa: BLE001 - report, count
                return "unverified", cand, None, "could not date %s: %s" % (cand, exc)
            if when is None:
                return "unverified", cand, None, "could not date %s" % cand
        first = first or (cand, when)
        if NOW - when >= datetime.timedelta(days=MIN_AGE):
            return "update", cand, when, ""
    return "waiting", first[0], first[1], "%s is %s old, under %d days" % (first[0], age(first[1]), MIN_AGE)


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


# When each listed Docker Hub tag was last pushed, from the same listing.
HUB_DATES = {}


def hub_date(repo, tag):
    when = HUB_DATES.get((repo, tag))
    if when is None:
        info = hub_tag(repo, tag) or {}
        when = info.get("tag_last_pushed") or info.get("last_updated")
    return stamp(when)


def ghcr_auth(name):
    return {"Authorization": "Bearer " + fetch("https://ghcr.io/token?scope=repository:%s:pull" % name)["token"]}


def ghcr_date(name, tag):
    """When a GHCR tag was built: the org.opencontainers.image.created
    annotation of its index or a manifest, else its image config created."""
    auth = ghcr_auth(name)
    key = "org.opencontainers.image.created"
    man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (name, tag), dict(auth, Accept=ACCEPT))
    when = stamp((man.get("annotations") or {}).get(key))
    if when or "manifests" not in man and "config" not in man:
        return when
    if "manifests" in man:
        subs = [m for m in man["manifests"] if (m.get("platform") or {}).get("architecture") not in (None, "unknown")]
        if not subs:
            return None
        pick = next((m for m in subs if m["platform"]["architecture"] == "arm64"), subs[0])
        when = stamp((pick.get("annotations") or {}).get(key))
        if when:
            return when
        man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (name, pick["digest"]), dict(auth, Accept=ACCEPT))
        when = stamp((man.get("annotations") or {}).get(key))
        if when:
            return when
    cfg = fetch("https://ghcr.io/v2/%s/blobs/%s" % (name, man["config"]["digest"]), auth)
    return stamp(cfg.get("created"))


def platforms(repo, tag, ghcr):
    """The architectures the pinned tag actually publishes. A tag that exists
    and is current can still be unrunnable on the Pi: mvance/unbound:1.22.0 was
    amd64-only, and nothing here noticed."""
    if not ghcr:
        info = hub_tag(repo, tag) or {}
        return {i.get("architecture") for i in info.get("images", [])} - {None, "unknown"}
    name = repo[len("ghcr.io/"):]
    auth = ghcr_auth(name)
    man = fetch("https://ghcr.io/v2/%s/manifests/%s" % (name, tag), dict(auth, Accept=ACCEPT))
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
            # on any page, is a list this cannot trust: an empty or truncated
            # one reads as "current", so it goes to the caller, which counts it.
            if exc.code != 404:
                raise
            break
        for r in data.get("results", []):
            out.append(r["name"])
            HUB_DATES[(repo, r["name"])] = r.get("tag_last_pushed") or r.get("last_updated")
        if not data.get("next"):
            break
    return out


def ghcr_tags(repo):
    """Every tag, page by page. GHCR answers at most 1000 tags a page,
    whatever n asks, so a repository with more tags than that, signature
    tags among them, would otherwise seem to end before its newest release."""
    auth = ghcr_auth(repo)
    tags, last = [], None
    for _ in range(50):
        url = "https://ghcr.io/v2/%s/tags/list?n=1000" % repo + ("&last=%s" % last if last else "")
        page = fetch(url, auth).get("tags") or []
        tags += page
        if len(page) < 1000:
            return tags
        last = page[-1]
    raise RuntimeError("more than 50000 tags, so the list was not read to its end")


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
    """The leading dotted version of a tag, v-prefix ignored. None for a bare
    integer or a date stamp, which cannot be told apart from a build number."""
    m = lead_str(t)
    return tuple(int(n) for n in m.lstrip("v").split(".")) if m else None


def released(t, tags, pin):
    """Whether a tag names a release. One with fewer leading parts than the pin
    is an alias that moves with its line, and names a release only once that
    line holds a release as many parts long as the pin, pre-releases aside:
    valkey/valkey 9.2-alpine was 9.2.0-rc1-alpine, digest for digest, on
    2026-10-10, when 9.2 had no release (personal/ found it)."""
    if len(lead(t)) >= len(pin):
        return True
    return any(lead(r) and len(lead(r)) >= len(pin) and lead(r)[:len(lead(t))] == lead(t)
               and not PRE.search(r[len(lead_str(r)):]) for r in tags)


def report(image, name, tag, newer, date_of, known, major, kind):
    """A pin with newer releases, newest first: an update, waiting, or a
    release that could not be dated. Returns whether it counts as behind.
    known gives a date the listing already holds, asking nothing."""
    status, cand, when, note = choose(newer, date_of, known)
    if status == "waiting":
        say("  ~  %-46s %s: %s, %s old. Under %d days, not counted" % (image, kind, cand, age(when), MIN_AGE))
        WAITING.append(image)
    elif status == "unverified":
        say("  ?  %-46s %s: %s, but %s" % (image, kind, cand, note))
    else:
        say(" %s-> %-46s %s: %s" % ("!" if major(cand) else " ", image, kind, cand))
    record(name, image, tag, status, cand, when or known(cand), major(cand), note)
    return status != "waiting"


# Tags written as ${VAR} are resolved from .env, falling back to .env.example
# so the check is useful before the gateway is configured.
env = {}
for path in (".env.example", ".env"):
    if os.path.exists(path):
        for line in open(path):
            if "=" in line and not line.lstrip().startswith("#"):
                k, _, v = line.strip().partition("=")
                env[k] = v

# Pins held deliberately, each by its reference as the stacks write it. The
# reason lives beside the pin in the stack file and in AGENTS.md §5. This list
# only stops a decided question being re-asked daily.
HELD = {
    "docker.io/library/postgres": "a major is a pg_upgrade once there is data, not a tag",
    "docker.io/ubuntu/squid": "tracks the 26.04 LTS rock, as a 26.10 or 27.04 track is an interim base, not a supported upgrade",
}
SEEN = set()

behind = 0
untagged = 0
for line in sys.stdin:
    source, _, image = line.strip().partition("\t")
    if not image:
        continue
    pi = source.startswith(("stacks/", "images/", "scripts/"))
    image = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)(?::[?+-][^}]*)?\}",
                   lambda m: env.get(m.group(1), m.group(0)), image)
    image, _, digest = image.partition("@")
    name = short(image.rpartition(":")[0] or image)
    if "${" in image:
        # Never skip in silence: an image this cannot resolve is an image whose
        # pin nobody is checking, which is indistinguishable from a current one.
        say("  ?  %-46s unresolved variable, not checked" % image)
        record(name, image, None, "unverified", note="unresolved variable")
        behind += 1
        continue
    repo, _, tag = image.rpartition(":")
    SEEN.add(repo)
    if not repo or "/" in tag:
        # No tag floats on :latest, so nothing pins the image and nothing here
        # can say whether it runs on the Pi. A colon before the last slash is a
        # registry port, not a tag.
        say("  !! %-46s has no explicit tag, not checked" % image)
        record(short(image), image, None, "unverified", note="no explicit tag")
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
        say("  ?  %-46s could not query: %s" % (image, exc))
        record(name, image, tag, "unverified", note="could not query: %s" % exc)
        behind += 1
        continue

    if not present:
        say("  !! %-46s pinned tag does not exist upstream" % image)
        record(name, image, tag, "unverified", note="pinned tag does not exist upstream")
        behind += 1
        continue

    if pi:
        try:
            archs = platforms(plain if not ghcr else repo, tag, ghcr)
        except Exception as exc:                   # noqa: BLE001 - report, count
            say("  ?  %-46s could not read its platforms: %s" % (image, exc))
            record(name, image, tag, "unverified", note="could not read its platforms: %s" % exc)
            behind += 1
            continue
        if "arm64" not in archs:
            say("  !! %-46s publishes no linux/arm64 image (%s)" % (image, ",".join(sorted(archs)) or "none"))
            record(name, image, tag, "unverified", note="publishes no linux/arm64 image")
            behind += 1
            continue

    def date_of(cand, ghcr=ghcr, repo=repo, plain=plain):
        return ghcr_date(repo[len("ghcr.io/"):], cand) if ghcr else hub_date(plain, cand)

    def known(cand, ghcr=ghcr, plain=plain):
        return None if ghcr else stamp(HUB_DATES.get((plain, cand)))

    rx = shape(tag)
    candidates = sorted({t for t in tags if rx.fullmatch(t)}, key=version)
    newest = candidates[-1] if candidates else tag

    if version(newest) <= version(tag):
        # A tag-shape change upstream (0.3 -> v0.5.0, 10.11.11 -> 12.1ubu2604-ls50)
        # leaves nothing in the shape of the pin to compare against, so "current"
        # would be reported for ever. Look across shapes before saying so. A
        # tag naming only a line counts once that line has a release, until
        # then it can be a release candidate under another name.
        pin = lead(tag)
        cross = sorted({t for t in tags if pin and lead(t) and not PRE.search(t[len(lead_str(t)):])
                        and lead(t)[:len(pin)] > pin and released(t, tags, pin)}, key=lead) if pin else []
        if cross and repo not in HELD:
            if report(image, name, tag, cross[::-1], date_of, known,
                      lambda c, pin=pin: lead(c)[:1] != pin[:1], "newer in another tag shape"):
                behind += 1
        else:
            try:
                moved = rebuilt("ghcr.io" if ghcr else "docker.io",
                                repo[len("ghcr.io/"):] if ghcr else hub_repo(plain), tag, digest)
            except Exception as exc:                   # noqa: BLE001 - report, count
                say("  ?  %-46s could not read the digest its tag names: %s" % (image, exc))
                record(name, image, tag, "unverified", note="could not read the digest its tag names: %s" % exc)
                behind += 1
                continue
            if moved:
                say("  ~> %-46s rebuilt: the tag names %s now, not %s" % (image, moved[:19], digest[:19]))
                record(name, image, tag, "rebuilt", tag, note="the tag now names %s" % moved)
                behind += 1
            else:
                say("  ok %-46s current" % image)
                record(name, image, tag, "current")
    elif repo in HELD:
        # A hold keeps the version, not the bytes. A tag rebuilt under it is
        # the weekly digest refresh, as it is for any other pin.
        try:
            moved = rebuilt("ghcr.io" if ghcr else "docker.io",
                            repo[len("ghcr.io/"):] if ghcr else hub_repo(plain), tag, digest)
        except Exception as exc:                       # noqa: BLE001 - report, count
            say("  ?  %-46s could not read the digest its tag names: %s" % (image, exc))
            record(name, image, tag, "unverified", note="could not read the digest its tag names: %s" % exc)
            behind += 1
            continue
        if moved:
            say("  ~> %-46s rebuilt, held at %s: the tag names %s now, not %s"
                % (image, tag, moved[:19], digest[:19]))
            record(name, image, tag, "rebuilt", tag, note="the tag now names %s, and %s" % (moved, HELD[repo]))
            behind += 1
        else:
            say("  -- %-46s held at %s: %s" % (image, tag, HELD[repo]))
            record(name, image, tag, "held", note="%s (newest beyond the hold: %s)" % (HELD[repo], newest))
    else:
        newer = [t for t in reversed(candidates) if version(t) > version(tag)]
        if report(image, name, tag, newer, date_of, known, lambda c, tag=tag: version(c)[:1] != version(tag)[:1], "newer"):
            behind += 1

# Plugin pins are not images. experimental.plugins.<name>.version in the Traefik
# static template names a Go module tag that the loop above never sees, so a
# newer plugin would otherwise never be reported and a hold on it would go
# stale in silence. proxy.golang.org answers for any public module. Upper-case
# letters in a module path are escaped as !x there.
template = os.path.join("config", "templates", "traefik", "traefik.yaml.tmpl")
if os.path.exists(template):
    text = open(template).read()
    for module, pinned in re.findall(r"moduleName:\s*(\S+)\s*\n\s*version:\s*(\S+)", text):
        escaped = re.sub(r"[A-Z]", lambda m: "!" + m.group(0).lower(), module)
        label = "plugin %s" % module.rsplit("/", 1)[-1]
        name = module.rsplit("/", 1)[-1]
        SEEN.add(module)
        try:
            latest = fetch("https://proxy.golang.org/%s/@latest" % escaped)["Version"]
        except Exception as exc:                   # noqa: BLE001 - report, continue
            say("  ?  %-46s could not query proxy.golang.org: %s" % (label, exc))
            record(name, module, pinned, "unverified", note="could not query proxy.golang.org: %s" % exc)
            behind += 1
            continue
        if version(latest) <= version(pinned):
            say("  ok %-46s current (%s)" % (label, pinned))
            record(name, module, pinned, "current")
        elif module in HELD:
            say("  -- %-46s held at %s: %s" % (label, pinned, HELD[module]))
            record(name, module, pinned, "held", note="%s (newest beyond the hold: %s)" % (HELD[module], latest))
        else:
            def info(ver, escaped=escaped):
                return stamp(fetch("https://proxy.golang.org/%s/@v/%s.info" % (escaped, ver)).get("Time"))
            newer = [latest]
            if MIN_AGE:
                try:
                    listed = urllib.request.urlopen(
                        "https://proxy.golang.org/%s/@v/list" % escaped, timeout=TIMEOUT).read().decode().split()
                except Exception:                  # noqa: BLE001 - the latest alone
                    listed = []
                newer = sorted({v for v in listed + [latest] if version(v) > version(pinned)
                                and not PRE.search(v)}, key=version, reverse=True) or [latest]
            status, cand, when, note = choose(newer, info)
            major = version(cand)[:1] != version(pinned)[:1]
            if status == "waiting":
                say("  ~  %-46s %s, newer: %s, %s old. Under %d days, not counted" % (label, pinned, cand, age(when), MIN_AGE))
                WAITING.append(label)
            elif status == "unverified":
                say("  ?  %-46s %s, newer: %s, but %s" % (label, pinned, cand, note))
                behind += 1
            else:
                say(" %s-> %-46s %s, newer: %s" % ("!" if major else " ", label, pinned, cand))
                behind += 1
            record(name, module, pinned, status, cand, when, major, note)

# A hold matching no pin holds nothing, as both did once every reference named
# its registry (observed: postgres reported newer at 19-alpine), so it counts.
for key in sorted(set(HELD) - SEEN):
    say("  !! %-46s held, but no pin here is that reference: the hold is idle" % key)
    record(short(key), key, None, "unverified", note="a hold that matches no pin")
    behind += 1

if JSON:
    print(json.dumps({"repo": "gateway", "checked": iso(NOW), "min_age_days": MIN_AGE, "pins": PINS},
                     ensure_ascii=False, indent=1))
    sys.exit(0)

print()
if WAITING:
    print("%d pin(s) with a newer release under %d days old, waiting." % (len(WAITING), MIN_AGE))
if behind:
    print("%d pin(s) behind, missing, unrunnable on the Pi or unverified. A version-line" % behind)
    print("change is marked with !: read the upstream release notes before moving it,")
    print("and record it in AGENTS.md.")
else:
    print("Every other pin is current or deliberately held." if WAITING else "Every pin is current or deliberately held.")

# Drift is reported, not failed: moving a pin is a decision. An image with no
# tag has no pin to drift from, so it fails the run.
sys.exit(1 if untagged else 0)
'
