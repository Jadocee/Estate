# Upstream: what each image made here changes, and what would retire it

Eleven images are made here ([registry.md](registry.md)). One, the personal
VM's household job, is this tree's own. Nine of the other ten are upstream's
image with a change over it, each for the same reason: a page or a job that
asked a third party for a file told it the household's address and when it
was in use, so the file is served from the household's own origin instead,
or asked of the publisher itself. changedetection.io's also checks
certificates and starts with no watches of its own. The tenth,
FlareSolverr's, is for its browser: Debian's current packages over
upstream's, Chromium among them, and certificates checked
([security-audit-2026-11-16.md](security-audit-2026-11-16.md), finding 2).

**How a release is checked.** Each Dockerfile asserts the exact shape it
changes, a line, a URL or a count, and its build fails when upstream's moves.
The Images workflow
([.github/workflows/images.yml](../.github/workflows/images.yml)) builds every
image whose inputs change on a pull request into `main`, and publishes on a push
to `main`, so a release that moves what a patch expects fails there. Renovate's
pull requests into `dev` start no workflow, since Actions minutes are counted
(the root AGENTS.md §6), and such a release shows when a host builds it, which
stops before anything is replaced
([renovate.json5](../renovate.json5) names, on each request, what to read). The
inventory is this page, and the assertions are in each Dockerfile, read at the
line its header names.

**What would retire each.** The review's F8 asked for the request upstream
that would let a patch go. None has been filed: an issue on another
project's repository is the operator's to open. The wording below is a draft
for each.

| Image | What it changes | What would retire it | The request, in one line |
|---|---|---|---|
| gateway/images/uptime-kuma | the country-flag font its page loads, served by Kuma from its own copy rather than fetched from jsDelivr | Kuma passing its bundled font's URL to country-flag-emoji-polyfill, which takes one | "Serve the flag font from Kuma's own assets: the polyfill already takes a URL, and the image already carries the font." |
| media/images/homarr | every icon address its code gives jsDelivr, moved to `/icons/` on Homarr's origin, and the boards' icons served from there. Valkey's server and client in Redis's place, started by `run.sh` on a dump of their own | a setting for the icons' base address | "Make the dashboard-icons base URL configurable, so a self-hosted Homarr can serve its icons." |
| media/images/tdarr | Monaco, its plugin and flow editor, served from Tdarr's public folder rather than jsDelivr | Monaco in Tdarr's own build, or a setting for the loader's path | "Bundle Monaco with the web UI, or let @monaco-editor/loader's path be set." |
| media/images/bazarr | its announcements asked of GitHub first, where it already falls back | the order reversed upstream, or a setting for the address | "Fetch the announcements from GitHub first, the copy jsDelivr mirrors." |
| media/images/dispatcharr | Redis's packages purged, Valkey's server and client in their place, and uWSGI starting `valkey-server` | Valkey in the all-in-one image upstream | "Run Valkey rather than Redis in the all-in-one image." |
| media/images/flaresolverr | Debian's current packages over upstream's, Chromium among them and no older than the Dockerfile's `CHROMIUM_FLOOR`. The two switches by which its browser takes any certificate removed | a release at each Debian Chromium update, and certificate checks on by default | "Rebuild on each Debian Chromium security update, and make --ignore-certificate-errors a setting, off by default." |
| apps/images/bentopdf | every engine, worker and font its tools fetch from jsDelivr, githack and Google Fonts, served from the image | a self-hosted build with its assets local | "Offer a build of the self-hosted image whose engines and fonts ship inside it." |
| apps/images/changedetection | html2canvas and piexifjs, its diff page's two scripts, served from its own static files, certificates checked on every fetch, and no default watches on a fresh datastore | the two scripts bundled, certificate checks on by default or as a setting, and a setting for the default watches | "Verify TLS certificates in the requests fetcher, or make it a setting, and let a fresh install start without the example watches." |
| apps/images/it-tools | My IP's country data served beside the page rather than from jsDelivr | a setting for the lookup data's base address | "Let the iplookup data's URL be configured, or ship the data with the build." |
| apps/images/searxng | ClearURLs' rules asked of GitHub first, where ClearURLs publishes them | the publisher's address first upstream | "Ask ClearURLs' own publication before the jsDelivr mirror in CLEAR_LIST_URL." |
| personal/tools/wallos | its logo search asking GitHub's raw host, not jsDelivr, for the two icon collections | a setting for the collections' address | "Let the icon search's sources be configured, or ask each collection's own host." |

When a request lands upstream, the patch goes in the same commit as the
pin that brings the release, and its row here goes with it.
