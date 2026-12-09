"""The weekly scan's findings: what Trivy reported for each line of
estate-images.txt, which of it is new, and the alert that says so.
scripts/scan.sh runs it, and make findings shows what it kept.

  findings.py plan LIST                each line of LIST to scan, as its
                                       number, platform and reference, tab
                                       separated. Fails, naming each, while a
                                       line is not of the list's form
  findings.py collect LIST WORK STATE  Trivy's report for each line, WORK/N.json,
                                       or why there is none, WORK/N.err, kept in
                                       STATE/findings.json. Prints the alert for
                                       what is new, its title and then its
                                       message, or nothing
  findings.py commit STATE             takes what collect found as known
  findings.py show STATE [WORD]        the last scan by image, and each new
                                       finding. With WORD, every finding of
                                       each image whose name or use holds it
  findings.py summary STATE            the last scan in a line, for smoke.sh

A finding is a vulnerability rated high or critical that a newer release of
its package fixes, in an image on a platform. The image is known by its name
alone, whatever its tag or digest, so a pin's move carries its findings with
it and only what the move brings is new. The first scan's findings are taken
as known without an alert. An image that could not be scanned keeps the
findings it was known to have, so they are not new when it next is.
Standard library only.
"""
import datetime
import json
import os
import re
import signal
import sys
import tempfile

LINE = re.compile(r"(linux/(?:amd64|arm64))\s+((?:[a-z0-9-]+\.)+[a-z]{2,}(?::[0-9]+)?/[a-z0-9._/-]+"
                  r":[A-Za-z0-9._-]+@sha256:[0-9a-f]{64})\s+(\S.*)")
SEVERITIES = ("CRITICAL", "HIGH")
# An ntfy message holds 4,096 bytes, so the alert names this many images at
# most, and counts the rest.
ALERT_IMAGES = 20


def stop(text, code=1):
    print(text, file=sys.stderr)
    sys.exit(code)


def plural(n, one, many):
    return "%d %s" % (n, one if n == 1 else many)


def entries(path):
    """Each line of the list as its number, platform, reference and use, or
    its number, None and the line itself where it is not of the list's form."""
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except OSError as err:
        stop("%s could not be read: %s" % (path, err.strerror))
    for n, line in enumerate(lines, 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = LINE.fullmatch(line)
        yield (n, m.group(1), m.group(2), m.group(3)) if m else (n, None, line, None)


def name_of(ref):
    return ref.split("@", 1)[0].rsplit(":", 1)[0]


def shown(ref):
    return ref.split("@", 1)[0]


def write_json(path, doc, indent=None):
    fd, part = tempfile.mkstemp(dir=os.path.dirname(path) or ".", prefix=".%s." % os.path.basename(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(doc, fh, indent=indent, sort_keys=True)
            fh.write("\n")
        os.replace(part, path)
    except BaseException:
        if os.path.exists(part):
            os.unlink(part)
        raise


def read_json(path, what):
    try:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as err:
        stop("%s, %s, could not be read: %s. Remove it, and the next scan makes it again." % (what, path, err))
    if not isinstance(doc, dict) or doc.get("version") != 1:
        stop("%s, %s, is not of version 1. Remove it, and the next scan makes it again." % (what, path))
    return doc


def found_in(path, ref):
    """The findings in Trivy's JSON report at path, or None and why not."""
    try:
        with open(path, encoding="utf-8") as fh:
            doc = json.load(fh)
    except (OSError, ValueError) as err:
        return None, "Trivy's report could not be read: %s" % err
    if not isinstance(doc, dict) or doc.get("SchemaVersion") != 2 or doc.get("ArtifactName") != ref:
        return None, "Trivy's report is not one of its schema 2 for this image"
    found = {}
    for result in doc.get("Results") or []:
        for v in (result or {}).get("Vulnerabilities") or []:
            if v.get("Severity") not in SEVERITIES or not v.get("FixedVersion"):
                continue
            key = (v.get("VulnerabilityID") or "", v.get("PkgName") or "")
            if all(key):
                found.setdefault(key, {"id": key[0], "pkg": key[1], "severity": v["Severity"],
                                       "installed": v.get("InstalledVersion") or "", "fixed": v["FixedVersion"]})
    return sorted(found.values(), key=lambda f: (SEVERITIES.index(f["severity"]), f["id"], f["pkg"])), None


def why_not(work, n):
    try:
        with open(os.path.join(work, "%d.err" % n), encoding="utf-8", errors="replace") as fh:
            lines = [line.strip() for line in fh if line.strip()]
    except OSError:
        lines = []
    return lines[-1][:300] if lines else "Trivy gave no reason"


def counted(findings, only_new=False):
    counts = {}
    for f in findings:
        if f.get("new") or not only_new:
            counts[f["severity"]] = counts.get(f["severity"], 0) + 1
    return ", ".join("%d %s" % (counts[s], s.lower()) for s in SEVERITIES if s in counts)


def plan(list_path):
    bad = good = 0
    for n, platform, ref, _ in entries(list_path):
        if platform is None:
            print("line %d of the list is not a platform, a reference pinned by digest and where it is used: %s"
                  % (n, ref[:120]), file=sys.stderr)
            bad += 1
        else:
            print("%d\t%s\t%s" % (n, platform, ref))
            good += 1
    if not good:
        stop("%s names no image to scan." % list_path)
    sys.exit(1 if bad else 0)


def collect(list_path, work, state):
    images, failed = [], []
    for n, platform, ref, used in entries(list_path):
        if platform is None:
            failed.append({"platform": "", "ref": ref[:200], "used_by": "", "why": "not a line of the list's form"})
            continue
        report = os.path.join(work, "%d.json" % n)
        found, why = found_in(report, ref) if os.path.exists(report) else (None, why_not(work, n))
        if found is None:
            failed.append({"platform": platform, "ref": ref, "used_by": used, "why": why})
        else:
            images.append({"platform": platform, "ref": ref, "used_by": used, "findings": found})

    known_doc = read_json(os.path.join(state, "known.json"), "The findings known from earlier scans")
    first = known_doc is None
    known = set() if first else {tuple(k) for k in known_doc.get("keys") or [] if isinstance(k, list) and len(k) == 4}
    current = {(i["platform"], name_of(i["ref"]), f["id"], f["pkg"]) for i in images for f in i["findings"]}
    unscanned = {(f["platform"], name_of(f["ref"])) for f in failed if f["platform"]}
    new = set() if first else current - known
    for i in images:
        for f in i["findings"]:
            f["new"] = (i["platform"], name_of(i["ref"]), f["id"], f["pkg"]) in new
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat()
    write_json(os.path.join(state, "findings.json"),
               {"version": 1, "scanned": now, "first": first, "images": images, "failed": failed}, indent=1)
    write_json(os.path.join(state, "known.next.json"),
               {"version": 1, "keys": sorted(list(k) for k in current | {k for k in known if k[:2] in unscanned})})

    total = sum(len(i["findings"]) for i in images)
    fresh = sum(1 for i in images for f in i["findings"] if f["new"])
    print("Scanned %d of %s: %s in all%s." % (
        len(images), plural(len(images) + len(failed), "image", "images"),
        plural(total, "fixable vulnerability", "fixable vulnerabilities"),
        ", taken as known, since this is the first scan here" if first else ", %d new" % fresh), file=sys.stderr)
    if not fresh:
        return
    hit = [i for i in images if any(f["new"] for f in i["findings"])]
    print("Renovate VM: %s in %s" % (plural(fresh, "new fixable vulnerability", "new fixable vulnerabilities"),
                                     plural(len(hit), "image", "images")))
    print("the weekly scan found %s that a newer package fixes, which no scan before it had:"
          % plural(fresh, "vulnerability", "vulnerabilities"))
    for i in hit[:ALERT_IMAGES]:
        print("%s, on %s: %s." % (i["used_by"], i["platform"].split("/")[1], counted(i["findings"], only_new=True)))
    if len(hit) > ALERT_IMAGES:
        print("And %s more." % plural(len(hit) - ALERT_IMAGES, "image", "images"))
    print("make findings on the VM lists each one.")


def commit(state):
    part = os.path.join(state, "known.next.json")
    if not os.path.exists(part):
        stop("No scan has left findings to take as known in %s." % state)
    os.replace(part, os.path.join(state, "known.json"))


def last_scan(state):
    doc = read_json(os.path.join(state, "findings.json"), "The last scan's findings")
    if doc is None:
        return None, ""
    when = datetime.datetime.fromisoformat(doc["scanned"]).astimezone().strftime("%a %d %b %Y %H:%M %Z")
    return doc, when


def summary(state):
    doc, when = last_scan(state)
    if doc is None:
        print("no scan has ended here yet")
        return
    findings = [f for i in doc["images"] for f in i["findings"]]
    new = sum(1 for f in findings if f.get("new"))
    print("the last scan, %s, found %s in %s of %d%s%s" % (
        when, plural(len(findings), "fixable vulnerability", "fixable vulnerabilities"),
        plural(sum(1 for i in doc["images"] if i["findings"]), "image", "images"),
        len(doc["images"]) + len(doc["failed"]),
        ", %d new" % new if new else "",
        ", and could not scan %d" % len(doc["failed"]) if doc["failed"] else ""))


def show(state, word=None):
    doc, when = last_scan(state)
    if doc is None:
        print("No scan has ended here yet. make scan runs one.")
        return
    images = sorted(doc["images"], key=lambda i: (
        -sum(f["severity"] == "CRITICAL" for f in i["findings"]), -len(i["findings"]), i["used_by"]))
    findings = [f for i in images for f in i["findings"]]
    new = sum(1 for f in findings if f.get("new"))
    print("The scan of %s: %s in %s of %d, %s." % (
        when, plural(len(findings), "fixable vulnerability", "fixable vulnerabilities"),
        plural(sum(1 for i in images if i["findings"]), "image", "images"), len(images) + len(doc["failed"]),
        "each taken as known, since it was the first scan here" if doc.get("first") else "%d new" % new))

    if word:
        chosen = [i for i in images if word.lower() in (i["ref"] + " " + i["used_by"]).lower()]
        if not chosen:
            print("\nNo image scanned has %r in its name or its use." % word)
        for i in chosen:
            print("\n%s, %s, on %s: %s" % (i["used_by"], shown(i["ref"]), i["platform"].split("/")[1],
                                           counted(i["findings"]) or "nothing fixable"))
            for f in i["findings"]:
                print("  %-8s  %-20s  %s %s, fixed in %s%s" % (f["severity"].lower(), f["id"], f["pkg"],
                                                             f["installed"], f["fixed"], "  (new)" if f.get("new") else ""))
    else:
        print("")
        for i in images:
            if i["findings"]:
                n = sum(1 for f in i["findings"] if f.get("new"))
                print("%s, %s, on %s: %s%s" % (i["used_by"], shown(i["ref"]), i["platform"].split("/")[1],
                                               counted(i["findings"]), ", %d new" % n if n else ""))
        clean = sum(1 for i in images if not i["findings"])
        if clean:
            print("%s with nothing fixable." % plural(clean, "image", "images"))
        if new:
            print("\nNew in that scan:")
            for i in images:
                for f in i["findings"]:
                    if f.get("new"):
                        print("  %s: %s %s in %s %s, fixed in %s" % (i["used_by"], f["severity"].lower(), f["id"],
                                                                    f["pkg"], f["installed"], f["fixed"]))
        print("\nmake findings IMAGE=<word> lists every finding of the images whose name or use holds the word.")
    if doc["failed"]:
        print("\nNot scanned:")
        for f in doc["failed"]:
            print("  %s, %s%s: %s" % (f["used_by"] or "a line of the list", shown(f["ref"]),
                                      ", on " + f["platform"].split("/")[1] if f["platform"] else "", f["why"]))


def main(argv):
    # Read through a pager or head, which may close early, as a list is.
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    usage = "usage: findings.py {plan LIST | collect LIST WORK STATE | commit STATE | show STATE [WORD] | summary STATE}"
    if not argv:
        stop(usage, 2)
    command, args = argv[0], argv[1:]
    if command == "plan" and len(args) == 1:
        plan(args[0])
    elif command == "collect" and len(args) == 3:
        collect(*args)
    elif command == "commit" and len(args) == 1:
        commit(args[0])
    elif command == "show" and len(args) in (1, 2):
        show(*args)
    elif command == "summary" and len(args) == 1:
        summary(args[0])
    else:
        stop(usage, 2)


if __name__ == "__main__":
    main(sys.argv[1:])
