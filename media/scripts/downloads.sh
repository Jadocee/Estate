#!/usr/bin/env bash
# The download side's wiring, as config/static/downloads/downloads.yaml
# declares it, through each app's own API:
#
#   the login of Prowlarr and each *arr, ARR_USER with ARR_PASSWORD, where an
#     app has none yet. With Forms required from .env (section 5) and no
#     account, an app's page admits no one and its host settings take no
#     change, so this comes first. A login that exists is left alone, its
#     password with it, whatever .env holds.
#   qBittorrent's categories, each saving under /data/torrents, with
#     automatic torrent management on and its default save path there.
#   each *arr's root folder, hardlinks and completed download handling on,
#     and its qBittorrent client, signed in by qBittorrent's API key, sending
#     to its category and removing a torrent once it is imported or failed.
#   Prowlarr's application for each *arr that runs, its FlareSolverr proxy
#     with the flaresolverr profile on, and the declared indexers, tagged
#     declared, which Prowlarr hands every *arr.
#
# What the file does not name is left alone: another category, root folder or
# client, or an indexer made in Prowlarr's UI. An indexer tagged declared that
# the file no longer names is removed. Each app tests what it is given as it
# saves it, the client against qBittorrent, an application against its *arr,
# an indexer against its site through the tunnel, so a save that fails names
# what failed and changes nothing.
#
#   ./scripts/downloads.sh              converge
#   ./scripts/downloads.sh --check      compare, change nothing. What make smoke runs
#   ./scripts/downloads.sh --expected   check the declaration alone, asking no app.
#                                       What validate.sh runs
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"

mode=converge
case "${1:-}" in
  --check) mode=check ;;
  --expected) mode=expected ;;
  '') ;;
  *) echo "usage: $0 [--check | --expected]" >&2; exit 2 ;;
esac
load_env "${ROOT}/.env"

# The data directories host-prep.sh makes, as the containers see them.
dirs="$(DATA_ROOT=/data CONFIG_ROOT=/config media_dirs | grep '^/data/')"

MODE="${mode}" DECL="${ROOT}/config/static/downloads/downloads.yaml" STACK="${ROOT}/stacks/vpn.yaml" DIRS="${dirs}" python3 - <<'PY'
import json, os, re, sys, time, urllib.error, urllib.parse, urllib.request
import yaml

env = os.environ
check = env["MODE"] == "check"
decl = yaml.safe_load(open(env["DECL"], encoding="utf-8")) or {}
host = env.get("VM_MEDIA_HOST", "")
profiles = {p.strip() for p in env.get("COMPOSE_PROFILES", "").split(",") if p.strip()}
failed = []

ARRS = {
    "sonarr": dict(port=8989, api="v3", key="SONARR_API_KEY", title="Sonarr", kind="Sonarr",
                   category="tvCategory", imported="tvImportedCategory"),
    "radarr": dict(port=7878, api="v3", key="RADARR_API_KEY", title="Radarr", kind="Radarr",
                   category="movieCategory", imported="movieImportedCategory"),
    "lidarr": dict(port=8686, api="v1", key="LIDARR_API_KEY", title="Lidarr", kind="Lidarr",
                   category="musicCategory", imported="musicImportedCategory"),
    # Bookshelf is Readarr's fork, and keeps Readarr's names for its client's
    # fields and for Prowlarr's application.
    "bookshelf": dict(port=8787, api="v1", key="BOOKSHELF_API_KEY", title="Bookshelf", kind="Readarr",
                      category="musicCategory", imported="musicImportedCategory"),
}
PROWLARR = dict(port=9696, api="v1", key="PROWLARR_API_KEY", title="Prowlarr")
CLIENT = "qBittorrent"
FLARESOLVERR = "FlareSolverr"
MASKED = "********"


def say(kind, text):
    print("%-6s%s" % (kind, text))
    if kind == "FAIL":
        failed.append(text)


class Refused(Exception):
    def __init__(self, text, code=None):
        super().__init__(text)
        self.code = code


def reason(error):
    try:
        body = json.loads(error.read() or b"null")
    except ValueError:
        return "HTTP %d" % error.code
    if isinstance(body, list):
        return ", ".join(str(x.get("errorMessage") or x) for x in body if isinstance(x, dict)) or "HTTP %d" % error.code
    if isinstance(body, dict):
        return str(body.get("message") or body.get("error") or "HTTP %d" % error.code)
    return "HTTP %d" % error.code


def call(app, path, method="GET", body=None):
    url = "http://%s:%d/api/%s%s" % (host, app["port"], app["api"], path)
    request = urllib.request.Request(url, method=method, data=None if body is None else json.dumps(body).encode(),
                                     headers={"X-Api-Key": env[app["key"]], "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=300 if method != "GET" else 90) as response:
            raw = response.read()
    except urllib.error.HTTPError as error:
        raise Refused(reason(error), error.code) from None
    except OSError as error:
        raise Refused("%s did not answer at %s:%d: %s" % (app["title"], host, app["port"], error)) from None
    return json.loads(raw) if raw.strip() else None


def qbt(path, form=None):
    request = urllib.request.Request("http://%s:8080/api/v2%s" % (host, path),
                                     data=None if form is None else urllib.parse.urlencode(form).encode(),
                                     headers={"Authorization": "Bearer " + env["QBITTORRENT_API_KEY"]})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read()
    except urllib.error.HTTPError as error:
        raise Refused("qBittorrent answered %d to %s" % (error.code, path)) from None
    except OSError as error:
        raise Refused("qBittorrent did not answer at %s:8080: %s" % (host, error)) from None
    try:
        return json.loads(raw) if raw.strip() else None
    except ValueError:
        return raw.decode(errors="replace")


def fields(item):
    return {f["name"]: f.get("value") for f in item.get("fields", [])}


def with_fields(item, values):
    """The item with these fields set, every other field as it was."""
    out = dict(item)
    out["fields"] = [dict(f, value=values[f["name"]]) if f["name"] in values else f for f in item.get("fields", [])]
    missing = sorted(set(values) - {f["name"] for f in item.get("fields", [])})
    if missing:
        raise Refused("it has no field %s" % ", ".join(missing))
    return out


def same(a, b):
    """Equal as an app keeps it: an empty value and none are one."""
    return a == b or (a in (None, "") and b in (None, ""))


def differs(have, top, values):
    """What a saved item holds otherwise than wanted, a secret it masks aside."""
    seen = fields(have)
    wrong = [k for k, v in top.items() if have.get(k) != v]
    wrong += [k for k, v in values.items() if seen.get(k) != MASKED and not same(seen.get(k), v)]
    return sorted(wrong)


def tested(app, path, item):
    """Whether the app's own test passes on what it holds, a masked secret its stored one."""
    try:
        call(app, path + "/test", "POST", item)
        return None
    except Refused as error:
        return str(error) or "its test failed"


def resolve(value):
    """A declared value with each ${NAME} read from .env."""
    if not isinstance(value, str):
        return value
    def one(match):
        name = match.group(1)
        if not env.get(name):
            raise Refused("${%s} is empty or absent in .env" % name)
        return env[name]
    return re.sub(r"\$\{([A-Z][A-Z0-9_]*)\}", one, value)


def enabled(spec):
    return not spec.get("profile") or spec["profile"] in profiles


# ------------------------------------------------------------ the declaration
# Read before anything is asked of an app, so a declaration that could not
# converge changes nothing.
def declaration():
    problems = []
    stack = (yaml.safe_load(open(env["STACK"], encoding="utf-8")) or {}).get("services") or {}
    dirs = set(env["DIRS"].split())
    unknown = sorted(set(decl) - {"categories", "arrs", "indexers"})
    if unknown:
        problems.append("it holds %s, which nothing reads: categories, arrs and indexers alone" % ", ".join(unknown))
    categories = decl.get("categories") or {}
    for name, path in categories.items():
        if not re.fullmatch(r"[a-z0-9-]+", str(name)) or path != "/data/torrents/%s" % name or path not in dirs:
            problems.append("the category %s saves to %s: each saves to /data/torrents/<its name>, a directory"
                            " host-prep.sh makes" % (name, path))
    arrs = decl.get("arrs") or {}
    for name in sorted(set(ARRS) - set(arrs)):
        problems.append("%s runs in stacks/vpn.yaml and is not declared, so nothing would wire it" % name)
    for name, spec in arrs.items():
        if name not in ARRS:
            problems.append("%s is no *arr this converges, which are %s" % (name, ", ".join(ARRS)))
            continue
        spec = spec or {}
        want = ((stack.get(name) or {}).get("profiles") or [None])[0]
        if spec.get("profile") != want:
            problems.append("%s is declared under the profile %s, and stacks/vpn.yaml runs it under %s"
                            % (name, spec.get("profile"), want))
        root = spec.get("root")
        if not str(root).startswith("/data/media/") or root not in dirs:
            problems.append("%s's root %s is not a directory host-prep.sh makes under /data/media" % (name, root))
        if spec.get("category") not in categories:
            problems.append("%s sends to the category %s, which categories does not declare" % (name, spec.get("category")))
        if name in ("lidarr", "bookshelf"):
            for key in ("quality_profile", "metadata_profile"):
                if not isinstance(spec.get(key), str) or not spec[key]:
                    problems.append("%s's root folder needs %s, the name of one of its profiles" % (name, key))
    ratio = env.get("QBITTORRENT_SEED_RATIO", "0")
    labels = {}
    for key, spec in (decl.get("indexers") or {}).items():
        spec = spec or {}
        label = spec.get("name")
        if not re.fullmatch(r"[a-z0-9-]+", str(key)) or not isinstance(label, str) or not label.strip():
            problems.append("the indexer %s needs a key of lower-case letters, digits and hyphens, and a name" % key)
            continue
        labels.setdefault(label, []).append(key)
        if not re.fullmatch(r"[a-z0-9._-]+", str(spec.get("definition") or "")):
            problems.append("the indexer %s names no definition, as Prowlarr names its sites" % label)
        unknown = sorted(set(spec) - {"definition", "name", "private", "seed_ratio", "seed_time", "flaresolverr",
                                      "enable", "priority", "settings"})
        if unknown:
            problems.append("the indexer %s holds %s, which nothing reads" % (label, ", ".join(unknown)))
        if spec.get("flaresolverr") and "flaresolverr" not in profiles:
            problems.append("the indexer %s goes through FlareSolverr, and the flaresolverr profile is off" % label)
        limits = [k for k in ("seed_ratio", "seed_time") if k in spec]
        for k in limits:
            if not isinstance(spec[k], (int, float)) or isinstance(spec[k], bool) or spec[k] < 0:
                problems.append("the indexer %s's %s is not a number of at least 0" % (label, k))
        # The seeding policy: a private tracker's torrents seed to what it
        # asks, and nothing else seeds past QBITTORRENT_SEED_RATIO.
        if spec.get("private") and not limits:
            problems.append("the private indexer %s gives no seed_ratio or seed_time, so its every download would be"
                            " a hit-and-run" % label)
        if not spec.get("private") and "seed_ratio" in spec and ratio == "0":
            problems.append("the public indexer %s gives a seed_ratio, and QBITTORRENT_SEED_RATIO stops every public"
                            " torrent as it completes: qbittorrent-seeding.sh fails one" % label)
        for field, value in (spec.get("settings") or {}).items():
            refs = re.findall(r"\$\{([^}]*)\}", value) if isinstance(value, str) else []
            if re.search(r"(?i)key|pass|token|cookie|secret|auth", str(field)) and not (
                    isinstance(value, str) and re.fullmatch(r"\$\{[A-Z][A-Z0-9_]*\}", value)):
                problems.append("the indexer %s's %s looks like a secret, and is not a ${NAME} that .env holds"
                                % (label, field))
            for ref in refs:
                if not re.fullmatch(r"[A-Z][A-Z0-9_]*", ref):
                    problems.append("the indexer %s's %s names ${%s}, not a variable's name" % (label, field, ref))
                elif not env.get(ref):
                    problems.append("the indexer %s's %s names ${%s}, which is empty or absent in .env"
                                    % (label, field, ref))
    for label, keys in labels.items():
        if len(keys) > 1:
            problems.append("%s are all named %s" % (", ".join(sorted(keys)), label))
    return problems


problems = declaration()
if problems:
    for problem in problems:
        say("FAIL", "config/static/downloads/downloads.yaml: %s" % problem)
    sys.exit(1)
if env["MODE"] == "expected":
    count = lambda n, one, many: "%d %s" % (n, one if n == 1 else many)
    print("config/static/downloads/downloads.yaml wires %s, %s and %s, every secret in it named from .env" % (
        count(len(decl.get("categories") or {}), "category", "categories"),
        count(len(decl.get("arrs") or {}), "*arr", "*arrs"), count(len(decl.get("indexers") or {}), "indexer", "indexers")))
    sys.exit(0)

# ------------------------------------------------------------------ logins
apps = [PROWLARR] + [ARRS[name] for name, spec in (decl.get("arrs") or {}).items() if enabled(spec)]
for app in apps:
    try:
        config = call(app, "/config/host")
        user = config.get("username") or ""
        if user:
            if user == env.get("ARR_USER"):
                say("OK", "%s signs in as %s" % (app["title"], user))
            else:
                say("note", "%s keeps its own login, %s, not ARR_USER's" % (app["title"], user))
            continue
        if not env.get("ARR_USER") or not env.get("ARR_PASSWORD"):
            say("FAIL", "%s has no login, and ARR_USER or ARR_PASSWORD is empty in .env: the env step makes the password"
                % app["title"])
            continue
        if check:
            say("FAIL", "%s has no login, so its page admits no one: make downloads gives it ARR_USER's" % app["title"])
            continue
        config.update(username=env["ARR_USER"], password=env["ARR_PASSWORD"], passwordConfirmation=env["ARR_PASSWORD"])
        call(app, "/config/host/%d" % config["id"], "PUT", config)
        if (call(app, "/config/host").get("username") or "") != env["ARR_USER"]:
            raise Refused("it did not keep the login")
        say("SET", "%s signs in as %s, with ARR_PASSWORD" % (app["title"], env["ARR_USER"]))
    except Refused as error:
        say("FAIL", "%s's login: %s" % (app["title"], error))

# ------------------------------------------------------------- qBittorrent
try:
    prefs = qbt("/app/preferences")
    want = {"auto_tmm_enabled": True, "save_path": "/data/torrents"}
    wrong = (["auto_tmm_enabled"] if prefs.get("auto_tmm_enabled") is not True else []) + (
        ["save_path"] if str(prefs.get("save_path") or "").rstrip("/") != want["save_path"] else [])
    if not wrong:
        say("OK", "qBittorrent files each torrent under its category's path, by automatic torrent management")
    elif check:
        say("FAIL", "qBittorrent files torrents otherwise than the categories need, by its %s: make downloads"
            % ", ".join(wrong))
    else:
        qbt("/app/setPreferences", {"json": json.dumps(want)})
        say("SET", "qBittorrent's %s, so each torrent is filed under its category's path" % ", ".join(wrong))
    have = qbt("/torrents/categories") or {}
    for name, path in (decl.get("categories") or {}).items():
        current = have.get(name)
        if current is not None and (current.get("savePath") or "").rstrip("/") == path.rstrip("/"):
            say("OK", "qBittorrent's category %s saves to %s" % (name, path))
        elif check:
            say("FAIL", "qBittorrent's category %s %s: make downloads" % (
                name, "is missing" if current is None else "saves to %s, not %s" % (current.get("savePath"), path)))
        else:
            qbt("/torrents/createCategory" if current is None else "/torrents/editCategory",
                {"category": name, "savePath": path})
            kept = (qbt("/torrents/categories") or {}).get(name) or {}
            if (kept.get("savePath") or "").rstrip("/") != path.rstrip("/"):
                raise Refused("qBittorrent did not keep the category %s at %s" % (name, path))
            say("SET", "qBittorrent's category %s, saving to %s" % (name, path))
except Refused as error:
    say("FAIL", str(error))

# -------------------------------------------------------------- each *arr
for name, spec in (decl.get("arrs") or {}).items():
    app = ARRS[name]
    if not enabled(spec):
        continue
    title = app["title"]
    try:
        for path, key, what in (("/config/mediamanagement", "copyUsingHardlinks", "imports by hardlink"),
                                ("/config/downloadclient", "enableCompletedDownloadHandling",
                                 "imports each completed download")):
            config = call(app, path)
            if config.get(key) is True:
                say("OK", "%s %s" % (title, what))
            elif check:
                say("FAIL", "%s's %s is off: make downloads" % (title, key))
            else:
                call(app, "%s/%d" % (path, config["id"]), "PUT", dict(config, **{key: True}))
                say("SET", "%s %s" % (title, what))

        roots = {r["path"].rstrip("/") for r in call(app, "/rootfolder")}
        if spec["root"] in roots:
            say("OK", "%s keeps its library in %s" % (title, spec["root"]))
        elif check:
            say("FAIL", "%s has no root folder %s: make downloads" % (title, spec["root"]))
        else:
            body = {"path": spec["root"]}
            if "quality_profile" in spec:
                qualities = {p["name"]: p["id"] for p in call(app, "/qualityprofile")}
                metadata = {p["name"]: p["id"] for p in call(app, "/metadataprofile")}
                for kind, wanted, known in (("quality", spec["quality_profile"], qualities),
                                            ("metadata", spec["metadata_profile"], metadata)):
                    if wanted not in known:
                        raise Refused("it has no %s profile %s, only %s" % (kind, wanted, ", ".join(known)))
                body.update(name=spec["root"].rsplit("/", 1)[-1].capitalize(),
                            defaultQualityProfileId=qualities[spec["quality_profile"]],
                            defaultMetadataProfileId=metadata[spec["metadata_profile"]],
                            defaultMonitorOption="all", defaultNewItemMonitorOption="all", defaultTags=[])
                if name == "bookshelf":
                    body["isCalibreLibrary"] = False
            call(app, "/rootfolder", "POST", body)
            say("SET", "%s keeps its library in %s" % (title, spec["root"]))

        values = {"host": "localhost", "port": 8080, "useSsl": False, "urlBase": "",
                  "apiKey": env["QBITTORRENT_API_KEY"], "username": "", "password": "",
                  app["category"]: spec["category"], app["imported"]: "",
                  "initialState": 0, "sequentialOrder": False, "firstAndLast": False}
        top = {"enable": True, "removeCompletedDownloads": True, "removeFailedDownloads": True}
        mine = [c for c in call(app, "/downloadclient") if c.get("name") == CLIENT]
        if not mine:
            if check:
                say("FAIL", "%s has no download client %s: make downloads" % (title, CLIENT))
                continue
            schema = [s for s in call(app, "/downloadclient/schema") if s.get("implementation") == "QBittorrent"][0]
            call(app, "/downloadclient", "POST", dict(with_fields(schema, values), name=CLIENT, priority=1, tags=[], **top))
            say("SET", "%s sends downloads to qBittorrent in %s, by its API key" % (title, spec["category"]))
            continue
        have = mine[0]
        wrong = differs(have, top, values)
        broken = None if wrong else tested(app, "/downloadclient", have)
        if not wrong and not broken:
            say("OK", "%s sends downloads to qBittorrent in %s" % (title, spec["category"]))
        elif check:
            say("FAIL", "%s's download client %s %s: make downloads" % (
                title, CLIENT, "differs in %s" % ", ".join(wrong) if wrong else "fails its test: %s" % broken))
        else:
            call(app, "/downloadclient/%d" % have["id"], "PUT", dict(with_fields(have, values), **top))
            say("SET", "%s's download client %s, its %s" % (title, CLIENT, ", ".join(wrong) if wrong else "credentials"))
    except Refused as error:
        say("FAIL", "%s: %s" % (title, error))

# ---------------------------------------------------------------- Prowlarr
p = PROWLARR


def tag(label):
    for t in call(p, "/tag"):
        if t["label"] == label:
            return t["id"]
    if check:
        return None
    return call(p, "/tag", "POST", {"label": label})["id"]


def run(name, **body):
    """Runs one of Prowlarr's commands and waits for it to finish, up to ten minutes."""
    command = call(p, "/command", "POST", dict(body, name=name))
    for _ in range(120):
        state = call(p, "/command/%d" % command["id"])
        if state.get("status") in ("completed", "failed", "aborted", "cancelled", "orphaned"):
            return state.get("status")
        time.sleep(5)
    return "unfinished"


def save(path, have, item, what):
    """Creates or replaces one of Prowlarr's providers, which Prowlarr tests as it saves."""
    if have is None:
        call(p, path, "POST", item)
    else:
        call(p, "%s/%d" % (path, have["id"]), "PUT", dict(item, id=have["id"]))
    say("SET", what)


# Each part of Prowlarr's apart, so one that fails, an unreachable site or a
# FlareSolverr that cannot load its test page, holds up none of the others.
flaresolverr = None
try:
    # FlareSolverr shares gluetun's namespace with Prowlarr, so it answers on
    # the loopback they share.
    proxies = [x for x in call(p, "/indexerProxy") if x.get("name") == FLARESOLVERR]
    if "flaresolverr" in profiles:
        flaresolverr = tag("flaresolverr")
        values = {"host": "http://localhost:8191/", "requestTimeout": 60}
        tags = [flaresolverr] if flaresolverr is not None else []
        have = proxies[0] if proxies else None
        wrong = ["missing"] if have is None else differs(have, {"tags": tags}, values)
        if not wrong:
            say("OK", "Prowlarr routes each indexer tagged flaresolverr through FlareSolverr")
        elif check:
            say("FAIL", "Prowlarr's FlareSolverr proxy %s: make downloads" % (
                "is missing" if have is None else "differs in %s" % ", ".join(wrong)))
        else:
            schema = [s for s in call(p, "/indexerProxy/schema") if s.get("implementation") == "FlareSolverr"][0]
            item = dict(with_fields(have or schema, values), name=FLARESOLVERR, tags=tags)
            save("/indexerProxy", have, item, "Prowlarr routes each indexer tagged flaresolverr through FlareSolverr")
    elif proxies:
        say("note", "Prowlarr has a FlareSolverr proxy, and the flaresolverr profile is off: an indexer tagged for it fails")
except Refused as error:
    say("FAIL", "Prowlarr's FlareSolverr proxy: %s" % error)

# One application for each *arr that runs, by the names the hosts lines give
# them on media_apps, which Prowlarr and the *arrs share with gluetun.
try:
    held = {a.get("name"): a for a in call(p, "/applications")}
    schemas = {s["implementation"]: s for s in call(p, "/applications/schema")}
except Refused as error:
    held, schemas = None, None
    say("FAIL", "Prowlarr's applications: %s" % error)
for name, spec in (decl.get("arrs") or {}).items() if held is not None else []:
    app = ARRS[name]
    have = held.get(app["title"])
    try:
        if not enabled(spec):
            if have is None:
                continue
            if check:
                say("FAIL", "Prowlarr syncs to %s, whose %s profile is off: make downloads removes it" % (
                    app["title"], spec["profile"]))
            else:
                call(p, "/applications/%d" % have["id"], "DELETE")
                say("SET", "Prowlarr no longer syncs to %s, whose %s profile is off" % (app["title"], spec["profile"]))
            continue
        values = {"prowlarrUrl": "http://prowlarr:9696", "baseUrl": "http://%s:%d" % (name, app["port"]),
                  "apiKey": env[app["key"]]}
        top = {"implementation": app["kind"], "syncLevel": "fullSync"}
        wrong = ["missing"] if have is None else differs(have, top, values)
        broken = None if wrong else tested(p, "/applications", have)
        if not wrong and not broken:
            say("OK", "Prowlarr hands %s every indexer" % app["title"])
        elif check:
            say("FAIL", "Prowlarr's application %s %s: make downloads" % (app["title"], "is missing" if have is None else
                "differs in %s" % ", ".join(wrong) if wrong else "fails its test: %s" % broken))
        else:
            item = dict(with_fields(have or schemas[app["kind"]], values), name=app["title"], tags=[], **top)
            save("/applications", have, item, "Prowlarr hands %s every indexer" % app["title"])
    except Refused as error:
        say("FAIL", "Prowlarr's application %s: %s" % (app["title"], error))

# The declared indexers, matched by name and tagged declared.
declared = None
try:
    declared = tag("declared")
    defs = {d.get("definitionName"): d for d in call(p, "/indexer/schema")}
    wanted_defs = {spec["definition"] for spec in (decl.get("indexers") or {}).values()}
    if not check and wanted_defs - set(defs):
        # Prowlarr fetches its definitions through the tunnel as it starts,
        # and again on its schedule. A fresh install can be asked before.
        run("IndexerDefinitionUpdate")
        defs = {d.get("definitionName"): d for d in call(p, "/indexer/schema")}
    profiles_held = call(p, "/appprofile")
    held = {i.get("name"): i for i in call(p, "/indexer")}
    names = set()
    for key, spec in (decl.get("indexers") or {}).items():
        label = spec["name"]
        names.add(label)
        try:
            schema = defs.get(spec["definition"])
            if schema is None:
                raise Refused("Prowlarr has no definition %s, which it fetches through the tunnel as it starts" %
                              spec["definition"])
            values = {k: resolve(v) for k, v in (spec.get("settings") or {}).items()}
            if "seed_ratio" in spec:
                values["torrentBaseSettings.seedRatio"] = float(spec["seed_ratio"])
            if "seed_time" in spec:
                values["torrentBaseSettings.seedTime"] = int(spec["seed_time"])
            tags = sorted(t for t in [declared, flaresolverr if spec.get("flaresolverr") else None] if t is not None)
            top = {"enable": spec.get("enable", True), "priority": int(spec.get("priority", 25)),
                   "definitionName": spec["definition"]}
            have = held.get(label)
            wrong = ["missing"] if have is None else differs(have, top, values) + (
                [] if sorted(have.get("tags") or []) == tags else ["tags"])
            if not wrong:
                say("OK", "Prowlarr searches %s" % label)
            elif check:
                say("FAIL", "Prowlarr's indexer %s %s: make downloads" % (
                    label, "is missing" if have is None else "differs in %s" % ", ".join(wrong)))
            else:
                item = dict(with_fields(have or schema, values), name=label, tags=tags, **top)
                # The template's sync profile is 0, which Prowlarr refuses.
                if not item.get("appProfileId"):
                    item["appProfileId"] = profiles_held[0]["id"]
                save("/indexer", have, item, "Prowlarr searches %s, which it hands every *arr" % label)
        except Refused as error:
            say("FAIL", "Prowlarr's indexer %s: %s" % (label, error))
    for label, have in sorted(held.items()):
        if label in names:
            continue
        if declared is not None and declared in (have.get("tags") or []):
            if check:
                say("FAIL", "Prowlarr's indexer %s is tagged declared, and the file no longer names it: make downloads"
                    % label)
            else:
                call(p, "/indexer/%d" % have["id"], "DELETE")
                say("SET", "Prowlarr no longer searches %s, which the file no longer names" % label)
        else:
            say("note", "Prowlarr's indexer %s was made in its UI, and is left alone" % label)
except Refused as error:
    say("FAIL", "Prowlarr: %s" % error)


# What reached each *arr. Prowlarr syncs an indexer to every application
# whose sync categories it carries, as the indexer or the application
# changes, and an *arr tests each one it is given against Prowlarr. A test
# that fails, a site slow to answer or an indexer Prowlarr holds back after
# failures, leaves that *arr without it until Prowlarr's next sync, so one is
# asked for here.
def carried(indexer):
    cats = set()
    for c in (indexer.get("capabilities") or {}).get("categories") or []:
        cats.add(c["id"])
        cats.update(s["id"] for s in c.get("subCategories") or [])
    return cats


def owed():
    """The declared indexers each running *arr should hold and does not, by the names Prowlarr gives them."""
    held_ix = [i for i in call(p, "/indexer") if declared in (i.get("tags") or []) and i.get("enable")]
    apps_held = {a.get("name"): a for a in call(p, "/applications")}
    missing = {}
    for name, spec in (decl.get("arrs") or {}).items():
        app = ARRS[name]
        application = apps_held.get(app["title"])
        if not enabled(spec) or application is None:
            continue
        wanted = set(fields(application).get("syncCategories") or [])
        due = {"%s (Prowlarr)" % i["name"] for i in held_ix
               if carried(i) & wanted or any(w // 1000 * 1000 in carried(i) for w in wanted)}
        have = {i.get("name") for i in call(app, "/indexer")}
        if due - have:
            missing[app["title"]] = sorted(due - have)
    return missing


def stale():
    """Each *arr's indexers synced from one Prowlarr no longer has: they can only fail, and one keeps its
    name from the copy Prowlarr would sync in its place. A sync that outlives Prowlarr's own wait for an
    *arr's test leaves the *arr holding one Prowlarr did not record, which its removal then misses."""
    live = {i["id"] for i in call(p, "/indexer")}
    found = []
    for name, spec in (decl.get("arrs") or {}).items():
        app = ARRS[name]
        if not enabled(spec):
            continue
        for i in call(app, "/indexer"):
            m = re.match(r"^https?://prowlarr:9696/(\d+)/?$", str(fields(i).get("baseUrl") or ""))
            if m and int(m.group(1)) not in live:
                found.append((app, i))
    return found


try:
    for app, item in stale():
        if check:
            say("FAIL", "%s holds %s, synced from an indexer Prowlarr no longer has: make downloads removes it"
                % (app["title"], item["name"]))
        else:
            # Prowlarr removes its copies too, as it removes an indexer, and
            # may have reached this one first.
            try:
                call(app, "/indexer/%d" % item["id"], "DELETE")
            except Refused as error:
                if error.code != 404:
                    raise
            say("SET", "%s no longer holds %s, synced from an indexer Prowlarr no longer has" % (app["title"], item["name"]))
    if declared is not None:
        missing = owed()
        if missing and not check:
            # Each *arr tests every indexer it is handed, so a sync of a few
            # indexers to four of them takes minutes.
            run("ApplicationIndexerSync", forceSync=True)
            missing = owed()
        for title in [ARRS[n]["title"] for n, s in (decl.get("arrs") or {}).items() if enabled(s)]:
            if title in missing:
                say("FAIL", "%s lacks %s from Prowlarr, which has not synced it there or which %s refused on its test%s"
                    % (title, ", ".join(missing[title]), title, "" if check else ", even asked again"))
            else:
                say("OK", "%s holds every declared indexer it can search, from Prowlarr" % title)
except Refused as error:
    say("FAIL", "the indexers each *arr holds: %s" % error)

if failed:
    sys.exit(1)
PY
