#!/usr/bin/env python3
"""Checks across the estate's five directories, from the files themselves.

    tools/estate.py facts [--write]   docs/facts.md, the images each directory
                                      pins and builds; without --write, fail
                                      when the committed page differs
    tools/estate.py citations         fail an image reference, or a version
                                      beside an image's name, on a page of
                                      current state that is not its pin
    tools/estate.py links             fail a relative link to nothing
    tools/estate.py diagrams          fail a mermaid block outside the five
                                      directories that GitHub cannot render
    tools/estate.py digests           fail an image pulled, or an upstream
                                      stage, not pinned by tag and digest
    tools/estate.py sync-local-tags   give each image built here the tag of
                                      the release it builds from, as every
                                      validate.sh requires; Renovate runs it
                                      after moving a pin
    tools/estate.py check             all five, as CI runs them

Standard library only. Under GitHub Actions each failure is also printed as an
annotation on its line; a warning is printed in the log alone.
"""
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DIRS = ("gateway", "standby", "media", "apps", "personal")
FACTS = ROOT / "docs" / "facts.md"
ANNOTATE = os.environ.get("GITHUB_ACTIONS") == "true"

# Pages that record what was so on a date rather than what is so now. A
# version quoted there is evidence, not a claim about the pin.
HISTORY = re.compile(r"(^|/)(records|decisions|gaps|failure-modes)\.md$|^docs/architecture-review\.md$"
                     r"|^docs/history/|/docs/plans/|(^|/)PLAN\.md$")
# A line on a page of current state may quote another version on purpose: an
# example of a pin that never existed, or the version a test ran against. It
# says so with this marker.
NOT_A_PIN = "<!-- not a pin -->"

problems = []
warnings = []


def tracked(pattern="*"):
    out = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z", "--cached", "--others",
                          "--exclude-standard", pattern], capture_output=True, text=True, check=True).stdout
    return sorted(p for p in out.split("\0") if p and (ROOT / p).is_file())


def report(kind, path, line, message):
    (problems if kind == "error" else warnings).append("%s:%d: %s" % (path, line, message))
    if ANNOTATE and kind == "error":
        print("::error file=%s,line=%d::%s" % (path, line, message.replace("\n", " ")))


def split_ref(ref):
    """name, tag, digest of an image reference; tag or digest may be empty."""
    digest = ""
    if "@" in ref:
        ref, digest = ref.split("@", 1)
    name, tag = ref, ""
    if ":" in ref.rsplit("/", 1)[-1]:
        name, tag = ref.rsplit(":", 1)
    return name, tag, digest


def compose_files(d):
    files = [ROOT / d / "compose.yaml"] + sorted((ROOT / d / "stacks").glob("*.yaml"))
    return [f for f in files if f.is_file()]


def example_values(d):
    path = ROOT / d / ".env.example"
    text = path.read_text(encoding="utf-8") if path.is_file() else ""
    return dict(re.findall(r"(?m)^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", text))


def interpolate(value, env):
    """value with each ${VAR}, ${VAR:-default} or ${VAR:?message} as .env.example sets it."""
    def sub(m):
        var, op, rest = m.group(1), m.group(2) or "", m.group(3) or ""
        if env.get(var):
            return env[var]
        return rest if op in (":-", "-") else m.group(0)
    return re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)(?:(:?[-?])([^}]*))?\}", sub, value)


def services(d):
    """Each service of directory d: name, image, context, profiles, file, line."""
    out = []
    env = example_values(d)
    for f in compose_files(d):
        inside, svc = False, None
        # Top-level x- blocks a service merges with <<: *name, and the image
        # each sets, at its line, since a pin there is every merging service's.
        anchors, anchor = {}, None
        lines = f.read_text(encoding="utf-8").split("\n")
        for n, line in enumerate(lines, 1):
            m = re.match(r"^x-[A-Za-z0-9_-]+:\s*&([A-Za-z0-9_-]+)\s*$", line)
            if m:
                anchor = m.group(1)
                continue
            if anchor and re.match(r"^\S", line):
                anchor = None
            if anchor:
                m = re.match(r"^  image:\s*(.+?)\s*(?:\s#.*)?$", line)
                if m:
                    anchors[anchor] = (interpolate(m.group(1).strip("'\""), env), n)
                continue
            if re.match(r"^services:\s*$", line):
                inside = True
                continue
            if inside and re.match(r"^\S", line):
                inside, svc = False, None
            if not inside:
                continue
            m = re.match(r"^  ([A-Za-z0-9][A-Za-z0-9_.-]*):\s*$", line)
            if m:
                svc = {"dir": d, "service": m.group(1), "image": "", "context": "", "profiles": [],
                       "file": str(f.relative_to(ROOT)), "line": n, "image_line": n}
                out.append(svc)
                continue
            if svc is None:
                continue
            m = re.match(r"^    <<:\s*\[?([^\]#]*)\]?", line)
            if m and not svc["image"]:
                for ref in re.findall(r"\*([A-Za-z0-9_-]+)", m.group(1)):
                    if ref in anchors:
                        svc["image"], svc["image_line"] = anchors[ref]
            m = re.match(r"^    image:\s*(.+?)\s*(?:\s#.*)?$", line)
            if m:
                svc["image"], svc["image_line"] = interpolate(m.group(1).strip("'\""), env), n
            m = re.match(r"^      context:\s*['\"]?([^'\"\s#]+)", line)
            if m:
                svc["context"] = m.group(1)
            m = re.match(r"^    profiles:\s*\[([^\]]*)\]", line)
            if m:
                svc["profiles"] = [p.strip().strip("'\"") for p in m.group(1).split(",") if p.strip()]
    return out


def dockerfile_bases(d, context, compose_file):
    """The upstream images a build context's Dockerfile starts from."""
    base = ((ROOT / compose_file).parent / context).resolve()
    df = base / "Dockerfile"
    if not df.is_file():
        return []
    args, stages, out = {}, set(), []
    for n, line in enumerate(df.read_text(encoding="utf-8").split("\n"), 1):
        m = re.match(r"^ARG\s+([A-Za-z_][A-Za-z0-9_]*)=(\S+)", line)
        if m:
            args[m.group(1)] = m.group(2)
        m = re.match(r"^FROM\s+(?:--platform=\S+\s+)?(\S+)(?:\s+AS\s+(\S+))?", line, re.I)
        if m:
            ref = re.sub(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?", lambda v: args.get(v.group(1), v.group(0)), m.group(1))
            if ref not in stages:
                out.append((ref, str(df.relative_to(ROOT)), n))
            if m.group(2):
                stages.add(m.group(2))
    return out


def inventory():
    """The services that pull an image, and those that run one built here: a
    service with a build context, or one running the image another service
    of its directory builds."""
    pulled, built = [], []
    for d in DIRS:
        svcs = [s for s in services(d) if s["image"]]
        contexts = {s["image"]: s for s in svcs if s["context"]}
        for s in svcs:
            maker = contexts.get(s["image"])
            if maker:
                s["context"] = s["context"] or maker["context"]
                s["bases"] = dockerfile_bases(d, maker["context"], maker["file"])
                built.append(s)
            else:
                pulled.append(s)
    return pulled, built


def pins():
    """Every pinned image name, with each tag it is pinned at and where."""
    pulled, built = inventory()
    out = {}
    for s in pulled:
        name, tag, _ = split_ref(s["image"])
        out.setdefault(name, set()).add((tag, "%s:%d" % (s["file"], s["image_line"])))
    for s in built:
        for ref, f, n in s["bases"]:
            name, tag, _ = split_ref(ref)
            out.setdefault(name, set()).add((tag, "%s:%d" % (f, n)))
    return out


def aliases(name):
    """The spellings of an image's name that mean the same image."""
    parts = name.split("/")
    out = {name}
    if parts[0] in ("docker.io", "index.docker.io"):
        rest = parts[1:]
        out.add("/".join(rest))
        if rest[:1] == ["library"]:
            out.add("/".join(rest[1:]))
    elif "." not in parts[0] and ":" not in parts[0]:
        out.add("docker.io/" + name)
        if len(parts) == 1:
            out.update({"library/" + name, "docker.io/library/" + name})
    return out


def facts_text():
    pulled, built = inventory()

    def cell(s):
        return s.replace("|", "\\|")

    lines = [
        "# Facts",
        "",
        "Generated by `tools/estate.py facts --write` from every directory's Compose",
        "files and the Dockerfiles they build; do not edit by hand. CI fails while",
        "this page differs from what those files say, so it is never stale.",
        "",
        "## Images pulled",
        "",
        "| Directory | Service | Image | Tag | Digest | Profiles | Pinned at |",
        "|---|---|---|---|---|---|---|",
    ]
    for s in sorted(pulled, key=lambda s: (DIRS.index(s["dir"]), s["service"])):
        name, tag, digest = split_ref(s["image"])
        lines.append("| %s | %s | `%s` | `%s` | %s | %s | %s:%d |" % (
            s["dir"], s["service"], cell(name), cell(tag) if tag else "",
            "`%s`" % digest[:19] if digest else "none", ", ".join(s["profiles"]) or "always",
            s["file"], s["image_line"]))
    lines += [
        "",
        "## Images built here",
        "",
        "Each is upstream's image with this tree's changes over it; its tag names",
        "the upstream release it starts from, and no registry is asked for it by",
        "that name.",
        "",
        "| Directory | Service | Image | Built from | Upstream | Profiles |",
        "|---|---|---|---|---|---|",
    ]
    for s in sorted(built, key=lambda s: (DIRS.index(s["dir"]), s["service"])):
        bases = "<br>".join("`%s` (%s:%d)" % (cell(r), f, n) for r, f, n in s["bases"]) or "none read"
        context = (pathlib.Path(s["file"]).parent / s["context"]).as_posix()
        context = os.path.normpath(context)
        lines.append("| %s | %s | `%s` | %s | %s | %s |" % (
            s["dir"], s["service"], cell(s["image"]), context, bases, ", ".join(s["profiles"]) or "always"))
    counts = {d: sum(1 for s in pulled if s["dir"] == d) for d in DIRS}
    local = {d: sum(1 for s in built if s["dir"] == d) for d in DIRS}
    lines += [
        "",
        "## Counts",
        "",
        "| Directory | Services pulled | Services built here |",
        "|---|---|---|",
    ]
    for d in DIRS:
        lines.append("| %s | %d | %d |" % (d, counts[d], local[d]))
    lines.append("| all | %d | %d |" % (sum(counts.values()), sum(local.values())))
    return "\n".join(lines) + "\n"


def cmd_facts(write):
    text = facts_text()
    if write:
        FACTS.write_text(text, encoding="utf-8")
        print("wrote %s" % FACTS.relative_to(ROOT))
        return
    have = FACTS.read_text(encoding="utf-8") if FACTS.is_file() else ""
    if have != text:
        a, b = have.split("\n"), text.split("\n")
        first = next((i for i in range(max(len(a), len(b))) if i >= len(a) or i >= len(b) or a[i] != b[i]), 0)
        report("error", "docs/facts.md", first + 1,
               "docs/facts.md differs from the Compose files: run python3 tools/estate.py facts --write")
    else:
        print("OK    docs/facts.md says what the Compose files say")


def cmd_citations():
    index = {}
    for name, entries in pins().items():
        for spelling in aliases(name):
            index.setdefault(spelling, set()).update(t for t, _ in entries)
    short = {}
    for name, entries in pins().items():
        short.setdefault(name.split("/")[-1].lower(), set()).update(t for t, _ in entries)
    ref = re.compile(r"(?<![\w./-])([a-z0-9][a-z0-9._-]*(?:/[a-z0-9][a-z0-9._-]*)*):([A-Za-z0-9][A-Za-z0-9._-]*)(?![\w.:/-])")
    # A version, not an address or a size: two or three parts, followed by
    # neither a fourth nor a unit.
    prose = re.compile(r"(?i)(?<![\w/.-])(" + "|".join(sorted(map(re.escape, short), key=len, reverse=True))
                       + r")(?:'s)?[  ]+(?:\*\*|`)?v?(\d+(?:\.\d+){1,2})(?![.\d])(?!\s*[KMGT]i?B\b)")
    # A tag named alone, backticked, in a shape that one image's pins alone
    # have, letters and all: a briefing named Jellyfin's linuxserver tag a
    # move had passed, with no image name beside it for the two checks above.
    def shape(tag):
        return re.sub(r"\d+", "#", tag)
    owners = {}
    for name, entries in pins().items():
        for t, _ in entries:
            owners.setdefault(shape(t), {}).setdefault(name, set()).add(t)
    shapes = {s: next(iter(o.items())) for s, o in owners.items()
              if len(o) == 1 and re.search(r"[A-Za-uw-z]", s.replace("#", ""))}
    bare = re.compile(r"`([A-Za-z0-9][A-Za-z0-9._-]*)`")
    pages = [p for p in tracked("*.md") if not HISTORY.search(p)]
    checked = prosed = alone = 0
    for page in pages:
        for n, line in enumerate((ROOT / page).read_text(encoding="utf-8").split("\n"), 1):
            if NOT_A_PIN in line:
                continue
            for m in ref.finditer(line):
                name, tag = m.groups()
                if name in index:
                    checked += 1
                    if tag not in index[name]:
                        report("error", page, n, "`%s:%s` is not the pin, %s" % (
                            name, tag, " or ".join(sorted(index[name]))))
            for m in prose.finditer(line):
                prosed += 1
                name, version = m.group(1).lower(), m.group(2)
                versions = {re.match(r"v?(\d+(?:\.\d+)*)", t).group(1) for t in short[name]
                            if re.match(r"v?\d", t)}
                if versions and not any(v == version or v.startswith(version + ".") for v in versions):
                    report("error", page, n, "%s %s beside the image's name, which is pinned at %s: move "
                           "it, or mark a version kept as evidence with %s on its line" % (
                               m.group(1), version, " or ".join(sorted(short[name])), NOT_A_PIN))
            for m in bare.finditer(line):
                hit = shapes.get(shape(m.group(1)))
                if hit:
                    alone += 1
                    if m.group(1) not in hit[1]:
                        report("error", page, n, "`%s` has the shape of %s's tag, which is pinned at %s: move "
                               "it, or mark a version kept as evidence with %s on its line" % (
                                   m.group(1), hit[0], " or ".join(sorted(hit[1])), NOT_A_PIN))
    print("OK    %d image references, %d versions beside an image's name and %d tags named alone, on %d pages "
          "of current state, checked against their pins" % (checked, prosed, alone, len(pages)))


def cmd_links():
    link = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
    count = 0
    for page in tracked("*.md"):
        if HISTORY.search(page) and "records" in page:
            continue
        text = (ROOT / page).read_text(encoding="utf-8")
        fence = False
        for n, line in enumerate(text.split("\n"), 1):
            if line.lstrip().startswith("```"):
                fence = not fence
            if fence:
                continue
            for m in link.finditer(line):
                target = m.group(1)
                if re.match(r"^[a-z][a-z0-9+.-]*:", target, re.I) or target.startswith("#"):
                    continue
                path = target.split("#", 1)[0]
                if not path:
                    continue
                count += 1
                resolved = ((ROOT / page).parent / path).resolve()
                if not resolved.exists():
                    report("error", page, n, "the link to %s leads nowhere" % target)
    print("OK    %d relative links checked" % count)


# An image built here whose tag names another pin than its Dockerfile's
# upstream stage: the household job is tagged with the Actual it speaks to.
LOCKSTEP = {"personal-household": "docker.io/actualbudget/actual-server"}


def cmd_sync_local_tags():
    pulled, built = inventory()
    changed = 0
    for s in built:
        name, tag, _ = split_ref(s["image"])
        want = None
        if name in LOCKSTEP:
            want = next((split_ref(p["image"])[1] for p in pulled
                         if p["dir"] == s["dir"] and split_ref(p["image"])[0] == LOCKSTEP[name]), None)
        elif s["bases"]:
            want = split_ref(s["bases"][0][0])[1]
        if not want or want == tag:
            continue
        path = ROOT / s["file"]
        lines = path.read_text(encoding="utf-8").split("\n")
        old = lines[s["image_line"] - 1]
        new = old.replace("%s:%s" % (name, tag), "%s:%s" % (name, want), 1)
        if new == old:
            report("error", s["file"], s["image_line"], "could not move %s:%s to %s" % (name, tag, want))
            continue
        lines[s["image_line"] - 1] = new
        path.write_text("\n".join(lines), encoding="utf-8")
        changed += 1
        print("moved %s from %s to %s (%s:%d)" % (name, tag, want, s["file"], s["image_line"]))
    print("OK    %d tags of images built here moved to the release each builds from" % changed)


def cmd_digests():
    pulled, built = inventory()
    refs = [(s["image"], s["file"], s["image_line"]) for s in pulled]
    refs += [b for s in built for b in s["bases"]]
    seen = set()
    for ref, f, n in refs:
        if (f, n) in seen:
            continue
        seen.add((f, n))
        name, tag, digest = split_ref(ref)
        if not tag or not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            report("error", f, n, "%s is not pinned as name:tag@sha256:<index digest>" % ref)
    print("OK    %d image references pinned by tag and digest" % len(seen))


RENDERABLE = {
    "flowchart", "graph", "sequenceDiagram", "stateDiagram", "stateDiagram-v2", "classDiagram",
    "erDiagram", "journey", "gantt", "pie", "gitGraph", "mindmap", "timeline", "quadrantChart",
    "requirementDiagram", "C4Context", "sankey-beta", "block-beta", "xychart-beta",
}


def cmd_diagrams():
    known = set()
    for d in DIRS:
        example = ROOT / d / ".env.example"
        if example.is_file():
            known.update(re.findall(r"(?m)^([A-Za-z_][A-Za-z0-9_]*)=", example.read_text(encoding="utf-8")))
    blocks = 0
    for page in tracked("*.md"):
        if page.split("/", 1)[0] in DIRS:
            continue
        lines = (ROOT / page).read_text(encoding="utf-8").split("\n")
        inside, start, buf = False, 0, []
        for n, line in enumerate(lines, 1):
            if not inside and re.match(r"^\s*```mermaid\s*$", line):
                inside, start, buf = True, n, []
                continue
            if inside and re.match(r"^\s*```\s*$", line):
                inside, blocks = False, blocks + 1
                body = [b for b in buf if b.strip() and not b.strip().startswith("%%")]
                if not body:
                    report("error", page, start, "empty mermaid block")
                    continue
                kind = body[0].strip().split()[0].rstrip(";")
                if kind not in RENDERABLE:
                    report("error", page, start, "'%s' is not a diagram type GitHub renders" % kind)
                for b in buf:
                    if re.search(r"(?:fill|stroke|color)\s*:\s*#", b):
                        report("error", page, start, "a hardcoded colour, unreadable in one theme")
                    for var in re.findall(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", b):
                        if var not in known:
                            report("error", page, start, "${%s} is in no directory's .env.example" % var)
                continue
            if inside:
                buf.append(line)
        if inside:
            report("error", page, start, "mermaid fence is never closed")
    print("OK    %d mermaid diagrams outside the five directories well formed" % blocks)


def main(argv):
    if not argv or argv[0] not in ("facts", "citations", "links", "diagrams", "digests", "sync-local-tags",
                                   "check"):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    cmd = argv[0]
    if cmd in ("facts", "check"):
        cmd_facts("--write" in argv[1:] and cmd == "facts")
    if cmd in ("citations", "check"):
        cmd_citations()
    if cmd in ("links", "check"):
        cmd_links()
    if cmd in ("diagrams", "check"):
        cmd_diagrams()
    if cmd in ("digests", "check"):
        cmd_digests()
    if cmd == "sync-local-tags":
        cmd_sync_local_tags()
    for w in warnings:
        print("WARN  " + w)
    for p in problems:
        print("FAIL  " + p)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
