# Records — what was run, found and decided

Moved here from AGENTS.md on 2026-11-06, verbatim, when the five repositories
became one. Each section keeps its letter, so AGENTS.md's references to them
read here. New records go at the end, each under the next letter.

## 7a. Audit findings reported but not verified

From the configuration audit in §7.8. Each is a specific, checkable assertion
made by one agent against a pinned version's source. Ordered by what it would
cost if true.

**Eleven of the twelve are now settled** — struck through below, with the
outcome under "Second pass" at the end of this section. **One remains open:**
item 5 (the outpost `HostRegexp`) is rewritten and run against Traefik v3.7.13,
and merged (PR #30) before the operator's test against the live deployment,
which is still owed.
Do not act on a struck item again; do not assume an unstruck one is wrong.
§7.7's lost findings, re-derived, are recorded under "Third pass", last.

1. ~~**Squid may never start.**~~ Acted on. The mechanism was confirmed
   against Squid 6.6's own source — `setEffectiveUser()` at main.cc:1110
   precedes `accessLogInit()` at 1171, and `logfile_mod_stdio_open()` calls
   `fatalf()` on EACCES when the log's fatal flag is set, which `access_log`
   passes. Both directives are removed and the package default is used; see §5.
   The remaining link is now confirmed: the 24.04 image's own
   `/usr/local/bin/entrypoint.sh`, read from its layer, runs `tail -F` on both
   files as root. The move to the 26.04 rock puts Pebble between that tail and
   `docker logs`, so `cache-report.sh` now reads the file inside the container
   — see §5.
2. ~~**`max_filedescriptors` is lost.**~~ Confirmed and fixed — see below. `squid-conf:/etc/squid/conf.d` mounts
   *over* the directory, so the image's own snippets are replaced rather than
   added to, and Squid then sizes its fd table from the container's
   `RLIMIT_NOFILE` (commonly 1048576) instead of the 1024 the image chose.
   Note the trap recorded with it: narrowing that mount to a single file, the
   way §5 requires for the CrowdSec whitelist, would restore the image's
   `debian.conf` and its `http_access allow localnet`, which loads *before*
   ours and would silently reopen every `gw_edge` admin UI to any RFC1918
   client. The directory-level mount is load-bearing and was not written down.
3. ~~**`ubuntu/squid:6.6-24.04_beta` is a channel, not a pin.**~~ Confirmed,
   and answered by moving — see below. The tag is
   claimed to track the 24.04 archive, currently carrying Squid 6.13. If so,
   `check-tags.sh` reports no drift because the tag never moves, while the
   software under it does.
4. ~~**The per-router `tls:` blocks answer §7.6(c) — badly.**~~ Confirmed by
   three independent readings of Traefik v3.7's source, one of them trying to
   refute it, and fixed by the safe direction — see §5. Original text: Each of the eleven
   file-provider routers declares `tls: certResolver: letsencrypt` with no
   `domains`, which is claimed to discard the entrypoint's wildcard and order a
   separate single-hostname certificate per router, publishing the internal
   service map to Certificate Transparency. The entrypoint's
   `http.tls.domains` block would become live only once they are removed. The
   `authentik-outpost` router is worse: its rule is `HostRegexp`, from which
   `ParseDomains` extracts nothing, so its resolver is inert. **This is the one
   to check against `acme.json` after first issuance**, per §7.6(c) — getting
   it wrong serves no TLS at all.
5. **`HostRegexp(`^.+\.${DOMAIN}$`)` leaves the domain's dots unescaped**, so
   the outpost router also matches `a.exampleXcom`. Rewritten as
   ``Host(`*.${DOMAIN}`)`` in `authentik.yaml.tmpl`; the live test remains —
   see below.
6. ~~**`clientTrustedIPs` bypasses AppSec entirely.**~~ Confirmed in the
   plugin's `bouncer.go` at v1.7.1: `ServeHTTP` returns at
   `if isTrusted { bouncer.next.ServeHTTP(rw, req); return }`, which precedes
   both the AppSec branch and the decision cache. The WAF therefore never
   inspects `${LAN_SUBNET}` or `${WG_SUBNET}` on any chain carrying the
   middleware. No behaviour changed — that is what a trusted list is for — but
   it is now stated at the option, and in both "what LAN membership grants"
   tables, which described it only as "treated as trusted".
7. ~~**`crowdsecAppsecFailureBlock: "true"` does not fail open**~~ Confirmed; the claim was wrong, not the value — on an AppSec
   *error* (engine up, returning 500) — only on an outage. §5's row claims both
   halves fail the same way; that is true for unreachability and not for
   failure.
8. ~~**`crowdsecAppsecUnreadableBodyBlock` defaults to true**~~ Partly true, now stated explicitly —, refusing h2/h3
   bodies without a `Content-Length` on public routes, as a 403 that reads like
   a ban.
9. ~~**Vector's archive partitions by UTC day, not `${TZ}`.**~~ Confirmed, and
   fixed in two halves — see below. It happened because no `timezone` option was set — 10–11 hours out in Australia, against a header
   comment that says "day-partitioned". ~~Separately, records are filed by the
   day Vector *read* them, not the day in the record, so a restart across
   midnight files the backlog into the wrong day.~~ Fixed by `traefik_stream`
   and `container_stream` in `config/templates/vector/vector.yaml.tmpl`, save
   the unstamped Squid lines §7.27 records.
10. ~~**`docker_logs` has no checkpoint.**~~ Confirmed, and §5 now carries the
    limit — container logs written while Vector is down are lost. The Traefik access log is unaffected — it is a file
    source — but §5's durability claim is broader than that.
11. ~~**CrowdSec's file acquisition may not watch for a file that does not exist
    yet.**~~ Confirmed and fixed — Without `force_inotify: true`, a literal path matching nothing at
    startup is warned about and dropped, and `traefik` starts *after*
    `crowdsec`, so on a first bring-up the access log may never be read.
12. ~~**`DOCKER_HOST` and the `gw_socket` attachment on the CrowdSec agent are
    unused.**~~ Confirmed by reading `acquis.yaml`, which declares only file
    sources and the AppSec listener, so the docker datasource is never
    instantiated. Removed, along with the socket-proxy dependency. Re-add all
    three together with any docker acquisition.

### Second pass — resolved

Items 1, 6 and 12 were settled earlier. This pass settled the rest, each
against the pinned project's own source. Docker was unavailable throughout that
pass, so nothing below was confirmed by running it — except items 3, 5 and 9,
revisited later with the images run.

- **2 (`max_filedescriptors`) — confirmed and fixed.** The image ships
  `max_filedescriptors 1024` in `/etc/squid/conf.d/rock.conf`, which the
  directory-level mount hides. Restated in `gateway.conf.tmpl`, along with why
  the mount must stay a directory: mounting a single file instead restores the
  image's `debian.conf` and its enabled `http_access allow localnet`, which
  loads first and would undo the `internal_dst` deny.
- **3 (the Squid tag) — confirmed, and answered by moving.** `6.6-24.04_beta`
  carried Squid 6.13, built on 2025-11-24 (observed with `squid -v`); `_edge`
  carried 6.14, built on 2026-05-06; the archive was at 6.14-0ubuntu0.24.04.4.
  Both tags lacked a fix this deployment exposes (CVE-2026-47729). The pin is
  now `7.2-26.04_edge`, also a channel, but one rebuilt every few days — see
  §5. A digest pin was rejected because it freezes exactly those rebuilds.
- **5 (`HostRegexp` dots) — confirmed and rewritten; the live test remains.**
  The substituted domain's dots were unescaped, so the outpost router also
  matched `a.exampleXcom`. The impact was nil, since every name it admitted
  reached the same outpost on the same chain, but the rule in
  `config/templates/traefik/dynamic/authentik.yaml.tmpl` is now
  ``Host(`*.${DOMAIN}`) && PathPrefix(`/outpost.goauthentik.io/`)``, and since
  the L4 audit ``&& !PathPrefix(`/outpost.goauthentik.io/auth/`)`` too (§5, the
  outpost and `Authorization`); no path measured or probed below lies under
  `auth/`. At v3.7.13 a leading `*.` in `Host` stands for exactly one label,
  empty or not, compared without regard to case, and a trailing dot on the
  request or the rule is ignored (`DomainMatchHostExpression`,
  `pkg/muxer/muxer.go:23-31`; `host`, `pkg/muxer/http/matcher.go:71-122`; the
  v3 migration notes say the same since v3.7.0). Every host routed here is one
  label. Run on `traefik:v3.7.13` with all 25 routers rendered from this tree,
  file and label, on two entry points, the old rule on one and the new on the
  other, each router tagging its responses:
  - Unchanged: every one-label name, in any case and with a port. The outpost
    takes `/outpost.goauthentik.io/` on `auth`, `media`, `pve`, `requests` and
    an unrouted `x` under both rules, and `/` reaches the same router as before.
    Neither matches `${DOMAIN}` itself, nor `x` joined to it by anything but a
    dot, since the template always escaped that one.
  - No longer matched, the outpost before and 404 now: names with any or all
    of the domain's own dots replaced by another character (for
    `home.example.com`, `x.homeXexampleXcom`, `x.home-example-com`,
    `x.homeXexample.com` and `x.home.exampleXcom`), and names two or three
    labels deep.
  - Newly matched: a name with a trailing dot, and one whose first label is
    empty. `media.${DOMAIN}.` reached `jellyfin` and now reaches the outpost,
    as `media.${DOMAIN}` always has: `Host()` ignores the dot, and the regular
    expression did not. `.${DOMAIN}` answered 404 and now reaches the outpost,
    since `DomainMatchHostExpression` puts `*` in place of the first label
    whatever it holds. Both reach the same outpost on the same chain as any
    other name.

  Precedence is unchanged: both rules carry `priority: 1000`, and every other
  router on `websecure` takes its rule's length, which no legal name brings
  near 1000. The rule now names a domain, so Traefik adds an SNI route for
  `*.${DOMAIN}` with the default TLS options (logged at debug as `Adding route
  for *.<domain> with TLS options default`) in place of the catch-all that a
  rule with no domain adds (`pkg/server/router/tcp/manager.go:144`). Every
  router here uses the default options, and an SNI no router names still gets
  them from the entry point's fallback
  (`pkg/server/router/tcp/router.go:235-239`), so no connection's TLS changes;
  ACME still orders from the router's own `domains`
  (`pkg/provider/acme/provider.go:564`).

  A host the outpost's rule misses loses `sign_out` and the outpost's other
  paths, not sign-in. At Authentik 2026.8.3 forward auth handles the callback
  itself, recognised by its query, and a logout signed the same way
  (`src/outpost/proxy/application/handlers/forward.rs:98-108`); any other
  `/outpost.goauthentik.io/` path it lets through to the protected route once
  signed in. `sign_out` is served only by the outpost's own handlers
  (`application/mod.rs:127-139`), which for a protected host only the outpost
  router reaches. The access check in `validate.sh` (`covers`) now fails a
  forward-auth host on which that router's rule does not answer every path under
  the prefix but the forward-auth endpoints under `auth/`, which no router may
  hand a client (§5, the outpost and `Authorization`), and (`strays`) a rule
  that may answer any path outside it, which at priority 1000 would hand that
  path, on every host it names, to Authentik on `chain-identity`. It reads
  `Host` and `PathPrefix` alone, in the four spellings Traefik's parser
  registers for each (`pkg/rules/parser.go:43-46`) and with arguments Traefik
  accepts, and calls any other rule unreadable rather than passing it.

  It merged (PR #30) before this ran. The operator runs it from a LAN client
  inside `${ADMIN_SUBNET}`, with `D` and `P` set to `${DOMAIN}` and
  `${PI_LAN_IP}`:

  ```bash
  for h in "auth.$D" "media.$D" "pve.$D" "x.$D" "a.b.$D" "x.${D//./X}" "$D"; do
    curl -sk --resolve "$h:443:$P" -o /dev/null -w "%{http_code} $h\n" \
      "https://$h/outpost.goauthentik.io/ping"
  done
  ```

  and then reads, on the Pi, which router took each request:

  ```bash
  docker exec gw-traefik grep -F '"RequestPath":"/outpost.goauthentik.io/ping"' \
    /var/log/traefik/access.log | tail -n 7 | python3 -c '
  import json, sys
  for d in map(json.loads, sys.stdin):
      print(d["RequestHost"], d.get("RouterName") or "-", d["DownstreamStatus"])'
  ```

  once on the old rule, and again after pulling the change and running
  `make render`, whose `make validate` refuses to run until
  `HOMARR_OIDC_CLIENT_SECRET` is in `.env` (PLAN.md section 0 step 1).
  Both times `authentik-outpost@file` takes the first four
  names and never the apex; it takes `a.b` and the lookalike before the change
  only. Then, in a private window on that client, `https://pve.${DOMAIN}/`
  signs in through Authentik and lands back on Proxmox, and
  `https://pve.${DOMAIN}/outpost.goauthentik.io/sign_out` lands on Authentik's
  page at `auth.${DOMAIN}` saying "You've logged out of Proxmox VE." Only the
  outpost sends a browser there; the protected route would hand the path to
  Proxmox. That ends the outpost's sessions and the provider's tokens, not the
  Authentik session, so a later load of `pve` passes through `auth.${DOMAIN}`
  and lands on Proxmox without asking; the page's "Log out of authentik" ends
  that session too, and only after it does `pve` ask for a sign-in again. This
  step is read from Authentik 2026.8.3's source and has not been run:
  `handle_sign_out` (`handlers/mod.rs:317-360`) ends the outpost's sessions for
  the user and redirects to the provider's `end-session` endpoint, whose view
  (`authentik/providers/oauth2/views/end_session.py:133-215`) deletes the
  provider's tokens and runs its invalidation flow,
  `default-provider-invalidation-flow` per `access.yaml`, which has no stages,
  and then `SessionEndStage` (`authentik/flows/stage.py:301-349`), which shows
  the page and offers the brand's invalidation flow only as that link.
  `make validate` and `make smoke` pass on the Pi, and
  `./scripts/client-check.sh` on the client. Strike this item once all of that
  holds.
- **7 (`crowdsecAppsecFailureBlock`) — confirmed; the claim was wrong, not the
  value.** See the §5 row above.
- **8 (`crowdsecAppsecUnreadableBodyBlock`) — partly true, now stated.** The
  default is true, but the trigger is narrower than reported: it needs a body,
  HTTP/2 or 3, no `Content-Length`, *and* a POST/PUT/PATCH/DELETE. Written out
  explicitly at its existing value. One consequence at v1.7.1 turned out to be
  a defect rather than a posture: over HTTP/3 quic-go reports no
  `Content-Length` for *every* request, so, until `chain-public` was removed and
  `lan-only` added to `chain-identity` (§5, "Nothing is public but WireGuard"),
  a bodyless `DELETE` from outside the trusted ranges was refused with 403 over
  HTTP/3 while the same call over HTTP/2 succeeded. Since then no caller can
  tell the difference: a trusted one skips the plugin, and any other is refused
  by `lan-only` on both protocols. Upstream fixed it in #386 by dropping DELETE
  from the method list, which plugin v1.8.0 shipped and this repository pins
  at v1.8.1 since 2026-10-22 (§7j). Recorded in §8; the template comment says
  the list is tag-specific. Do not work around it with
  `crowdsecAppsecUnreadableBodyBlock: "false"` — at either tag that also forwards
  unreadable POST/PUT/PATCH bodies to AppSec headers-only, which is the gap the
  option exists to close.
- **9 (Vector's UTC partitions) — confirmed and fixed.** `timezone: local` now
  cuts the day directories on the container's own TZ. The second half, that
  records were filed by the day Vector *read* them, so a restart across
  midnight filed the backlog into the wrong day, needed the record's own time
  parsed in the remap, and is fixed in
  `config/templates/vector/vector.yaml.tmpl`. `traefik_stream` makes the
  access log's own `time`, logrus's RFC 3339 stamp with Traefik's offset, the
  event timestamp. `container_stream` does the same for Squid, because the
  image's entrypoint tails `access.log`, `error.log`, `store.log` and
  `cache.log` into Pebble and `tail` repeats the last ten lines of each at
  every start, which Docker stamps with the time of the repeat: an access-log
  line is filed by the `%ts.%03tu` that opens it, and a `cache.log` line by
  Squid's local stamp (`debugLogTime`), read in `${TZ}`, which `gw-squid` and
  `gw-vector` share. Nothing writes `error.log` at `SQUID_7_2`, and
  `store.log` only with `cache_store_log`, which defaults to `none`. Other
  containers' lines keep Docker's stamp, taken as they are written. A Squid
  line with no stamp of its own, such as the indented continuation of a
  message, keeps Docker's stamp, and its repeat the day of the restart; so
  does a `cache.log` line stamped in the hour that repeats when daylight
  saving ends, a time that names two instants, which chrono 0.4.45 refuses
  (`Parsed::to_datetime_with_timezone`). §7.27 records that residue. A Traefik
  line without a readable `time` keeps the time Vector read it, is marked
  `gw_time_from: read`, and is reported at warn; a `gw-squid` line on Docker's
  stamp is marked `gw_time_from: docker` and is not reported, because Pebble's
  own lines and Squid's unstamped ones are part of normal running. Days are
  `${TZ}` days, not UTC ones, but the sink fixes its offset when it is built
  (`timezone_to_offset` at 0.59.0), so where `${TZ}` keeps daylight saving the
  boundary is an hour out from each change until Vector next starts: under
  `Australia/Sydney`, started at +10:00, a line stamped 00:30 +11:00 after the
  first midnight of daylight saving went to the day before. Run on
  `timberio/vector:0.58.0-alpine` with the rendered pipeline: a Traefik line
  stamped 23:59:30 on one day and a backlog stamped 00:00:30 the next, read on
  a third day either side of a restart, went to the first two days' files,
  where the old remap put both in the third; a line with no readable time went
  to the third, marked. With the real `docker_logs` source and the rock
  running the rendered `gateway.conf`, access-log and `cache.log` lines
  stamped either side of that midnight, written while Squid was stopped and
  repeated by `tail` when it started on the third day, went to their own days,
  and an indented continuation to the third, marked; the old remap put them
  all in the third.
- **10 (`docker_logs` has no checkpoint) — confirmed.** §5's Vector row now
  carries the limit.
- **11 (`force_inotify`) — confirmed and fixed.** Added to `acquis.yaml`.

### Third pass — §7.7 re-derived

The 80 candidates §7.7 closes with, one entry each: the claim, the verdict, the
source at the pinned tag, and where a confirmed one was fixed or recorded.
Plugin v1.7.1, CrowdSec v1.8.1, cs-firewall-bouncer v0.0.36, Traefik v3.7.13,
Authentik 2026.8.3 and Squid `SQUID_7_2` unless a line names another. A
refuted one's mechanism is usually real and harmless here; the line says why.
Do not act on these again.

- **plugin-01, AppSec's 401 at start-up fails the WAF closed — refuted.** The
  LAPI starts first in the same process and the entrypoint registers
  `BOUNCER_KEY_*` before `exec crowdsec` (`cmd/crowdsec/serve.go:358-385`,
  `build/docker/docker_start.sh:471-512`); the cold-cache case that does occur
  is agent-18.
- **plugin-02, the default 10 MiB body limit makes the engine drop an oversized
  body — confirmed false.** Only the first 10485760 bytes reach AppSec
  (`bouncer.go:762-772`; engine `pkg/appsec/request.go:338`). Fixed:
  `crowdsecAppsecBodyLimit: "65536"` (§5).
- **plugin-03, a request that outlasts the 10 s AppSec timeout passes
  uninspected — refuted.** True (`bouncer.go:252-258, 790-796`), but `lan-only`
  refuses every such caller and the engine still alerts and bans.
- **plugin-04, an expiring decision deletes a longer one for the same address —
  refuted.** The LAPI lists a value as deleted only when no longer decision for
  it remains (`pkg/database/decisions.go:159-184`).
- **plugin-05, `updateMaxFailure: "-1"` never resyncs after an outage, a restore
  or a re-registration — refuted.** The per-bouncer cursor moves only on a
  successful pull (`pkg/apiserver/controllers/v1/decisions.go:306-326`),
  `restore.sh` restarts Traefik, and a re-registered key starts at cursor 0.
- **plugin-06, the community blocklist's start-up pull always times out on a Pi
  — refuted.** 15,000 decisions took 1.3-1.4 s at a quarter of a CPU
  (`bouncer.go:250, 721`).
- **plugin-07, `streamStartupBlock` stalls every route at boot — refuted.** The
  LAPI refuses connections until it answers
  (`pkg/apiserver/apiserver.go:367-411`); only a wedged one costs a single 10 s
  stall per Traefik process.
- **plugin-08, `forwardedHeadersTrustedIPs` let a LAN source declare its client
  address — confirmed false.** The entry point deletes `X-Forwarded-For`
  (`pkg/middlewares/forwardedheaders/forwarded_header.go`; plugin
  `pkg/ip/ip.go:96-116`). Fixed: the option is gone from `crowdsec.yaml.tmpl`
  (§5).
- **plugin-09, the plugin would take a forged `X-Forwarded-For` once an entry
  point trusts one — confirmed, latent.** Traefik
  `forwarded_header.go:117-120`; plugin `pkg/ip/ip.go:96-129`. Fixed:
  `validate.sh` fails an entry point that sets `forwardedHeaders`, and a plugin
  middleware that sets `forwardedHeadersCustomName`, which reaches the same end
  through a header Traefik leaves alone (`ip.go:23-43`), or
  `forwardedHeadersTrustedIPs`.
- **plugin-10, docs/03 and the README promise AppSec protection that no admitted
  request gets — refuted.** The mechanism is real (agent-19,
  `bouncer.go:355-358`), but those sentences were true.
- **plugin-11, every untrusted body is buffered twice before `lan-only` refuses
  it — confirmed.** `bouncer.go:763-772`; 50 parallel 10 MiB uploads took
  Traefik to 2.2 GB. Fixed with plugin-02.
- **plugin-12, no caller here can see §8's HTTP/3 `DELETE` 403 — confirmed.**
  Only an untrusted caller reaches the refusal (`bouncer.go:341-358, 736-760`),
  and HTTP/3 shares HTTP/2's handler (Traefik
  `server_entrypoint_tcp_http3.go:67`). Recorded: §8's row and §7a item 8.
- **plugin-13, at INFO the plugin logs no ban and no AppSec refusal —
  confirmed.** `bouncer.go:443-472, 491`. Recorded: the §8 row and
  `crowdsec.yaml.tmpl` say to read it at DEBUG.
- **plugin-14, an outage keeps both protection and availability — confirmed
  false.** With `updateMaxFailure: "-1"` the stream never turns unhealthy and
  cached bans expire (`bouncer.go:393-399, 499-511`). Fixed:
  docs/03-security.md says stream mode picks availability.
- **plugin-15, AppSec inspects the Pi's own bridge-sourced requests — refuted.**
  True (`bouncer.go:347-358`), but `lan-only` refuses them whatever AppSec says.
- **plugin-16, only a forward put back on the router reaches the tripwire —
  confirmed false.** DMZ hosts and the Pi's containers do too. Fixed:
  `middlewares.yaml.tmpl`, §4, the README and docs/03.
- **plugin-17, nothing holds `clientTrustedIPs` equal to `lan-only` — refuted.**
  True, and no invariant asks it: a caller in one list alone is either refused
  by `lan-only` uninspected or inspected and then admitted
  (`bouncer.go:341-358`), and neither opens a route. `validate.sh` holds the
  two equal all the same: a range added to the list alone, such as the DMZ's,
  is let through with no ban lookup and no AppSec, so the tripwire never
  judges it.
- **plugin-18, unreadable bodies on methods other than POST, PUT, PATCH and
  `DELETE` pass uninspected — refuted.** True (`bouncer.go:735-761`), but no
  inspected caller reaches a backend.
- **plugin-19, range decisions are not matched at the HTTP layer — confirmed,
  and the host bouncer misses them too.** `bouncer.go:367, 672`. Recorded: §8's
  range row and docs/03.
- **plugin-20, a key outside the plugin's header pattern leaves every `crowdsec`
  chain unbuilt — confirmed.** `pkg/configuration/configuration.go:380-386`.
  Fixed: `validate.sh` holds `CROWDSEC_BOUNCER_KEY` to an alphabet narrower
  than the pattern's (§5).
- **plugin-21, option names might be matched by case and dropped — refuted.**
  Traefik decodes with `strings.EqualFold` on field names
  (`pkg/plugins/middlewareyaegi.go:94-98`, mapstructure 8508981c8b6c).
- **plugin-22, the decision stream keeps the key Traefik started with —
  confirmed.** `bouncer.go:300-324`. Fixed: §5's reload row, `setup.sh`'s
  comment and `make smoke`'s message.
- **plugin-23, the README's AppSec opt-out breaks the agent or saves nothing —
  confirmed.** An acquisition naming an absent appsec-config ends the agent
  (`pkg/acquisition/modules/appsec/config.go:248-262`), and leaving
  `COLLECTIONS` removes nothing installed
  (`build/docker/docker_start.sh:224-226`). Fixed: the README names all three
  files.
- **plugin-24, the v3.7.13 floor rested on a trailer path no backend sees —
  confirmed.** The plugin reads a body only for an untrusted caller
  (`bouncer.go:341-358, 762-772`), whom `lan-only` refuses; the trailer fix is
  Traefik `pkg/proxy/httputil/proxy.go:110-121`. Fixed: the §5 Traefik row
  rests it on CVE-2026-88009 and CVE-2026-88008.
- **plugin-25, decisions other than ban are not enforced — refuted.** True
  (`bouncer.go:662-672`), but nothing here makes another type, and a captcha
  fails closed.
- **plugin-26, the plugin's 403 carries no security headers — refuted.**
  Deliberate and harmless (`bouncer.go:443-453`).
- **plugin-27, usage metrics are refused and logged every 10 minutes —
  refuted.** The LAPI accepts them; only the boot-time line is real
  (`bouncer.go:513-533, 820-879`).
- **plugin-28, `defaultDecisionSeconds` caps streamed decisions — refuted.**
  Read only in live mode (`bouncer.go:536-596`).
- **plugin-29, §7.7 called the plugin cluster unverified — confirmed.** Fixed:
  §7.7 is closed.
- **agent-01, the community blocklist is enforced on every port, WireGuard's
  included, past the parser whitelist — confirmed.**
  `pkg/apiserver/apic.go:850-878`. Recorded: docs/03, the README and a §8 row,
  with the allowlist remedy.
- **agent-02, a refused enrol key stops the agent at every start — confirmed.**
  `build/docker/docker_start.sh:6, 425-438`. Fixed: `stacks/security.yaml` no
  longer enrols (§5).
- **agent-03, a bouncer restart during an outage drops every kernel ban —
  confirmed, narrowed.** `cmd/root.go:188-192`,
  `pkg/nftables/nftables_context.go:421-436`. Recorded: docs/03 and §8.
- **agent-04, hub content floats under the pinned image — confirmed.**
  `docker_start.sh` runs `cscli hub upgrade`. Recorded: a §5 row and §6.
- **agent-05, an enrolled console can add decisions no whitelist sees —
  confirmed.** `pkg/apiserver/papi.go`. Fixed with agent-02.
- **agent-06, the agent runs offline without an enrol key — confirmed false.**
  `pkg/apiserver/apic.go:36, 565-610`; `build/docker/docker_start.sh:414-438`.
  Fixed: docs/03 says what the Central API sees.
- **agent-07, the hub has no Authentik parser — confirmed false.**
  `firix/authentik-logs`. Fixed: §7.6 (a), `acquis.yaml` and docs/03.
- **agent-08, adopting it would ban no one — confirmed.** Every caller is
  whitelisted (`pkg/parser/whitelist.go:40-70`; hub
  `parsers/s01-parse/firix/authentik-logs.yaml`). Recorded: §7.6 (a).
- **agent-09, third-party hub items already run here — confirmed.**
  `ltsich/http-w00tw00t` and `LePresidente/http-generic-401-bf`, `-403-bf`.
  Recorded: §7.6 (a).
- **agent-10, the reason for keeping `crowdsecurity/linux` omitted `non-syslog`
  — confirmed.** Fixed: `stacks/security.yaml` and its §5 row.
- **agent-11, a whitelisted address can still be banned by hand — confirmed.**
  `pkg/parser/whitelist.go:42-74` runs on parsed events only. Fixed: `make ban`
  refuses one, in its IPv4-mapped spelling too (`Makefile`).
- **agent-12, the host bouncer never lengthens a kernel ban — confirmed.**
  `pkg/nftables/nftables.go:173-251`. Fixed: `make ban` restarts it when the
  address is already banned.
- **agent-13, the ban policy lives in the image's `profiles.yaml`, frozen by the
  volume — confirmed.** `config/profiles.yaml`;
  `build/docker/docker_start.sh:321-332` copies it once. Recorded: a §5 row.
- **agent-14, CrowdSec reads the access log from its end at every start —
  confirmed.** `pkg/acquisition/modules/file/run.go`. Recorded: a §5 row with
  the replay command, and `acquis.yaml`.
- **agent-15, lines between logrotate's rename and Traefik's reopen are never
  read — confirmed.** logrotate 3.22.0 `logrotate.c:2206-2268`. Recorded:
  `schedule.sh`, docs/03, §5 and §8.
- **agent-16, nothing checked that CrowdSec parses, attributes and inspects —
  confirmed, one mode refuted.** `pkg/acquisition/acquisition.go:319-412`,
  `pkg/acquisition/modules/appsec/config.go:187-297`. Fixed: `make smoke`
  checks all three, AppSec only while the plugin asks it (§7.9).
- **agent-17, one AppSec runner can be held so other requests pass uninspected —
  unverified.** Its verifier did not finish; §7.7 gives the test on the Pi.
- **agent-18, AppSec answers 401 while its key cache is cold and the LAPI slow —
  confirmed.** `pkg/acquisition/modules/appsec/config.go:389-436`. Recorded: the
  §5 fail-open row, `crowdsec.yaml.tmpl` and docs/03.
- **agent-19, AppSec stops no payload before a backend — confirmed.** A caller
  `lan-only` admits returns before AppSec (`bouncer.go:355-358, 488-496`), and
  both judge the TCP peer (Traefik `forwarded_header.go:117-120`). Fixed: §4,
  the README and docs/03.
- **agent-20, as plugin-23 — confirmed.** Fixed there.
- **agent-21, enrolment shares query strings with the console — confirmed.**
  `pkg/csconfig/console.go`. Fixed: hand enrolment with context off, which
  `make smoke` checks.
- **agent-22, metrics and pprof on 6060 leak to the bridge — refuted.** Real
  (`cmd/crowdsec/metrics.go:92-94`), but whoever reaches it already holds what
  it shows.
- **agent-23, a caller's own PTR record spares it every ban — confirmed.**
  `pkg/parser/enrich_dns.go`. Fixed: `stacks/security.yaml` disables
  `seo-bots-whitelist`, which `validate.sh` checks; the two collections it
  taints are no longer upgraded (`pkg/hubops/download.go:47-50`, §5).
- **agent-24, `cdn-whitelist` spares Cloudflare's addresses — refuted.** None
  reaches the logs CrowdSec reads (hub
  `postoverflows/s01-whitelist/crowdsecurity/cdn-whitelist.yaml`; nothing is
  published, and Traefik logs the TCP peer, `forwarded_header.go:118-119`).
- **agent-25, a changed `acquis.yaml` never reaches the agent — confirmed.**
  Acquisition is read at start and on SIGHUP alone (`cmd/crowdsec/serve.go:72,
  263, 378`). Fixed: `setup.sh`'s `rendered_state` hashes `STATIC_READS`, and
  `validate.sh` fails a file mounted from `config/static` that it omits.
- **agent-26, a `.yaml.local` overrides the bouncer's file — confirmed.**
  go-cs-lib v0.0.25 `csyaml`. Fixed: `bouncer-setup.sh` and `make smoke` refuse
  one.
- **agent-27, the host bouncer drops replies to the Pi's own connections —
  confirmed.** `pkg/nftables/nftables_context.go:275-335`. Recorded: docs/03,
  the README and §8.
- **agent-28, v0.0.38 makes "0.0.36, the newest stable bouncer" stale —
  refuted.** v0.0.38 is a pre-release the apt source does not serve.
- **agent-29, Authentik may not log a failed login at INFO — refuted.**
  `authentik/stages/password/stage.py:65-71`,
  `authentik/events/signals.py:94-109`.
- **docs-01, WireGuard peers reach the apps VM past Traefik — confirmed.**
  Fixed: `gateway.nft.tmpl` drops them, and `validate.sh`'s walk requires it.
- **docs-02, an outage leaves the kernel layer as it was — confirmed false.**
  Fixed with agent-03.
- **docs-03, a flush loses bans until the next refresh — confirmed false: until
  the bouncer restarts.** The sets are built at start and only added to
  (`cmd/root.go:183-192`, `pkg/nftables/nftables_context.go:393-419`). Fixed:
  docs/03, `gateway.nft.tmpl` and §8.
- **docs-04, as agent-06 — confirmed.** Fixed there.
- **docs-05, as plugin-23 — confirmed.** Fixed there.
- **docs-06, docs/02 listed `forwardedHeadersTrustedIPs` as a grant —
  confirmed.** Fixed with plugin-08.
- **docs-07, Squid resolves containers by name — confirmed false.**
  `dns_nameservers` replaces Docker's resolver
  (`src/dns_internal.cc:1602-1605`). Fixed: the README, `gateway.conf.tmpl`, §5
  and §8.
- **docs-08, DMZ and VPN clients pass through Squid — confirmed false.** Fixed:
  docs/02, and `validate.sh` fails a DMZ grant to any other container port on
  any bridge.
- **docs-09, an unfetchable plugin is fatal, and otherwise serves without the
  bouncer — confirmed false.** Fatal only with `abortOnPluginFailure`, else 404
  (`cmd/traefik/traefik.go:248-255`). Fixed: docs/03 and the §5 module-path row.
- **docs-10, the bouncer's package name is the one thing not pinned — confirmed
  false: its version floats.** Fixed: docs/03 and `bouncer-setup.sh`.
- **docs-11, the media VM sits behind `chain-internal` and the tunnel is its
  login — confirmed false.** `media.yaml.tmpl` puts only `jellyfin` and `seerr`
  on `chain-internal` and twelve routers on `chain-admin`. Fixed:
  docs/04-services.md's placement section.
- **docs-12, an LDAP bind appends a TOTP code — confirmed, conditional on the
  hand-made provider.** Only with `mfa_support` on and the second factor in its
  bind flow (Authentik `internal/outpost/flow/solvers_mfa.go:11-37`,
  `internal/outpost/ldap/bind/direct/bind.go:17`). Recorded: answered by the
  outpost's retirement (PLAN.md M3, D5).
- **docs-13, `intercept_header_auth` off stops an app password skipping the
  second factor — confirmed false.** The outpost signs the header in either way
  (Authentik `src/outpost/proxy/auth.rs:214-269`). Fixed: `authRequestHeaders`
  in `middlewares.yaml.tmpl`, `authentik-outpost` leaves out `/auth/`, and
  `validate.sh` checks both, a list written as a string and every path under
  `/auth/` included (§5).
- **docs-14, CrowdSec loses the access log after a rotation — refuted.** It
  follows the new file (nxadm/tail v1.4.11); the reopen window is agent-15.
- **docs-15, `curl -sI` proves `chain-internal` admits the LAN — confirmed
  false.** `api@internal` answers HEAD 405 (`pkg/api/dashboard/dashboard.go`).
  Fixed: docs/02, docs/05 and docs/06 use a GET.
- **docs-16, `make validate` fails every looser route sharing a host with
  `chain-admin` — confirmed, bar `authentik-outpost`.** Fixed: docs/03,
  invariant 12 and `validate.sh`'s message name it.
- **docs-17, the Proxmox routes are on `chain-authenticated` and pass only on
  200 — confirmed false.** `chain-admin`, any 2xx
  (`pkg/middlewares/auth/forward.go:285`). Fixed: docs/03 and its first diagram.
- **docs-18, the bouncer key is rendered into the middleware — confirmed
  false.** Fixed: docs/03, and `validate.sh` fails a rendered `traefik/dynamic`
  that carries it, and a key too short to tell from chance.
- **docs-19, the hub has no Authentik parser — confirmed false.** Fixed with
  agent-07.
- **docs-20, Debian, Ubuntu and Proxmox repositories are plain HTTP by default —
  confirmed false for Debian's cloud images and Proxmox's enterprise
  repositories.** `debian-cloud-images`
  `config_space/13/files/etc/apt/mirrors/`, read from GitHub copies,
  salsa.debian.org being unreachable (unverified upstream); pve-docs
  `pve-package-repos.adoc`. Fixed: docs/02 and the §5 Squid row.
- **docs-21, package indexes fetched by hash escape revalidation — refuted.**
  apt's `Cache-Control: max-age=0` still forces it (`src/refresh.cc:405-423`;
  apt 3.0.3).
- **docs-22, the plugin screens only DMZ hosts and router mistakes — confirmed
  false: the Pi's containers too.** Fixed with plugin-16.

---

## 7b. The apps and personal VMs — what was run, 2026-10-09

The wiring of selfhost-apps and selfhost-personal was proved on scratch
copies of this tree, never the repository, with a test `.env` made by
`./scripts/setup.sh --only env` and given non-placeholder `DOMAIN`,
`WG_HOST`, `ACME_EMAIL`, `CF_DNS_API_TOKEN` and `SECURITY_CONTACT`. What each
showed is in the §5 row it supports; this is the list, with what was only
read.

Run:

- **Before the change**, `validate.sh` at 3318c9b passed: exit 0, 79 OK.
- **The env step** wrote "thirteen generated secrets", the four new ones
  distinct 64-hex values, no `generate-with` left.
- **The old `validate.sh` against the new tree** failed three lines, all from
  the recovery probe at `192.168.0.23`, the address the VM list it held did
  not name: the drift invariant 15 now fails directly.
- **`validate.sh` as changed**, with the real sibling checkouts, partial and
  with no `.env`: exit 0, 89 OK, no FAIL, failover off and on
  (`DNS_VIP=192.168.0.53`, `STANDBY_LAN_IP=192.168.0.3`); 7 apps and 5
  personal ports and monitors agreeing, the four clients' IDs, issuers,
  endpoints, return addresses and scopes agreeing, each `.env` comparison a
  note. With copies of the three siblings given a `.env` aligned to the test
  one: 97 OK, shared values, profiles and client secrets agreeing.
- **Sixty-two crafted breakages**, each on its own copy, each caught by name:
  the VM lists, addresses, the firewall drop and the recovery refusal (§5);
  `chain-personal` and the bindings on it; the four clients' binding,
  grants, redirect matching and return route; `personal`'s place among the
  groups; the worker's and the server's secrets; the four secrets in `.env`;
  and on the siblings' side ports, syntax, health paths, profiles, service
  names, self-addresses, discovery slug, issuer, redirect, scopes, client
  IDs and secrets, shared values and profiles, and a checkout or `.env`
  missing (each a note). In the full run 61 matched; the sibling with no
  `.env` gave its note in words the harness did not yet expect, and matched
  when rerun against the wording the check now prints.
- **Traefik v3.7.14**, on a file provider: a router with
  `observability.accessLogs: false` logged nothing for a request with a
  query, one without it logged the query; a health check that followed an
  absolute redirect failed and took its server out (503), one told not to
  follow stayed healthy. Every rendered tree loaded with the API on: 26
  routers before, 37 after, the only disabled ones in both `dmz-api` and
  `authentik-outpost`, whose CrowdSec plugin could not be downloaded there;
  all twelve new routers enabled on their chains, backends and health paths;
  the set of warnings and errors unchanged.
- **`authentik-blueprints.sh --expected`**: four groups; 30 forward-auth
  providers, `api`, `mediahub` and the apps VM's seven unbound, the personal
  VM's five bound to `personal` alone; the outpost listing all 30; four
  clients with their IDs, redirects, grants and key, each secret's hash that
  of its `.env` value. Its comparison, driven with a live state built from
  the declaration and read back through the live read's group filter, named
  nothing, then each crafted drift (§5, the row on `personal`); one run that
  had not loaded `.env` passed a missing secret vacuously, and was rerun with
  it loaded.
- **`uptime-kuma.sh --expected`**: 39 monitors, six set aside, groups in
  status-page order; each VM's profiles gating its own group alone (§5).
- **Vector 0.59.0** running `remote.yaml.tmpl`'s remap over access-log
  lines: Ghostfolio's `/auth/<JWT>`, Actual's `token=` and a `code` and
  `state` joined by `\u0026` came out `REDACTED`; `/api/v1/auth/anonymous`
  and `/en/authors/eyJunk` were left whole.
- **`dmz-setup.sh`'s address check**, lifted out, since the script loads the
  host's firewall: `192.168.0.23` passed; `192.168.0.023`, `personal.lan`
  and an empty value were refused.
- **Compose** parsed the full `.env`, and refused it without
  `VM_PERSONAL_HOST`, `ACTUAL_OIDC_CLIENT_SECRET` or
  `LINKDING_OIDC_CLIENT_SECRET`, each by name.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0, from the
  shellcheck-py wheel in a scratch environment: `validate.sh` and the eight
  other changed scripts clean.
- **The documentation**: `validate.sh`'s diagram check passed all 17, and
  failed `docs/08-proxmox.md`'s with `VM_PERSONAL_HOST` taken out of
  `.env.example`; mermaid 11.4.1's own parser, under jsdom, parsed all 17
  and refused a broken block. No browser was at hand, so none was rendered,
  and whether the new labels overlap is unseen.

Read, not run:

- Anything applied to Authentik: its image could not be pulled, so the new
  group, providers, clients and the two mappings' expressions were never
  applied to 2026.8.3, nor was the live read that now lists `personal`
  (§7.35).
- The nftables drop and the recovery refusal for the personal VM on a kernel
  or through Traefik: each was proved by `validate.sh`'s walk and probe
  alone (§5).
- Monica's `/login` with a database behind it, the headers' effect in a
  browser (§7.36), and whether the 2026.8.3 outpost logs a search through
  `rd` (§7.34).
- The sibling `.env` comparisons against the real checkouts, which had none
  (§7.37).

Re-run once both siblings had had two rounds of fixes (linkding naming
`OIDC_RP_SCOPES`, Monica's mail on 465, ConvertX one conversion at a time),
on scratch copies of this tree, the three siblings and the standby, with
`.env` files made to agree: this one's by `./scripts/setup.sh --only env`
and the values it leaves to the operator, with `APPS_PROFILES=paste,watch`;
each sibling's from its `.env.example`, holding this one's `DOMAIN`,
`PI_LAN_IP`, `ADMIN_SUBNET` and its address, its `COMPOSE_PROFILES` equal
to the copy here, the client secrets equal to these, and its own secrets in
the shapes its env step makes:

- **`validate.sh`** with `MEDIA_REPO`, `APPS_REPO`, `PERSONAL_REPO` and
  `STANDBY_REPO` at the copies: exit 0, 100 OK, no FAIL; against the real
  sibling checkouts, which have no `.env`: 92 OK, no FAIL. Each sibling's own
  `validate.sh` on its copy, shellcheck on the path: exit 0 and no FAIL for
  each, 16 OK for selfhost-apps and for selfhost-personal, 14 for
  selfhost-media.
- **A hole, closed.** Nothing compared Traefik's health check of a VM's route
  with anything, though the §5 row on the siblings and the §8 row on a 503
  said the parity did: Wallos's health path changed there and corrected in
  its monitor alone, Wallos's check here asking `/`, and linkding's asking
  Actual's port each passed, exit 0 and no FAIL — a route that would answer
  503 with its service up. `sibling_parity` now holds each such check to the
  service's own healthcheck, on the container port the port it checks maps
  to, as it holds the monitor (invariant 16); those three, and SearXNG's
  path changed there and in its monitor, now fail by name.
- **Thirty-one crafted breakages**, each on its own copy, each caught by
  name: a port moved on either side, and a container port; a health path
  changed there, in a monitor, or in Traefik's check alone, and its port; a
  client secret differing on either side, Jellyfin's among them; a client
  ID, an issuer, a JWKS slug, a return address, a scope and a host
  differing; `COMPOSE_PROFILES` differing from either side's copy, a
  profile renamed and a service renamed; and `DOMAIN`, `PI_LAN_IP`,
  `ADMIN_SUBNET` and the VM's address differing.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0: `validate.sh` clean,
  its one style note (SC2001, line 363) as at 39833fd.

## 7c. The banner and the host — what was run, 2026-10-11

The banner was proved on scratch copies of this tree and its siblings, never
the repositories, with a test `.env` made as §7b's was. Homepage v2.4.0
(`sha256:643bd0be…`) ran from the Compose model, on stand-ins for its external
network and volume. What each showed is in the §5 row it supports; this is
the list, with what was only read.

Run:

- **The image.** The supplied file, 70,784 bytes, with its APP1 (EXIF, 1,666
  bytes) and APP11 (13,803 bytes) segments dropped and nothing else: 55,311
  bytes, sha256 `3a17116c…82299`, every decoded pixel the same as the
  original's.
- **Before the change**, `validate.sh` through the contract harness: exit 0,
  100 OK.
- **Homepage with the mount**, as nobody on a read-only root: the image
  read-only at `/app/public/images/purplecoral-header.jpg`;
  `/images/purplecoral-header.jpg` with `admin.${DOMAIN}`'s `Host` 200,
  `image/jpeg`, the same 55,311 bytes, and with `homepage:3000`'s 200; a
  foreign `Host` 400; the image's own file in that directory still served;
  an image not mounted 404; `custom.css` served as rendered.
- **In Playwright's Chromium**, screenshots at 390, 1280 and 1920 px wide:
  the banner 350 by 116.7, 1208 by 240 and 1720 by 240 px, its edges on the
  tiles', its corners theirs, 16 px above the widgets. Swept from 320 to
  3840 px: the brand whole at every width and no sideways scroll.
- **`validate.sh` as changed**: exit 0, 100 OK, no FAIL, its Homepage line
  naming `purplecoral-header.jpg` alone.
- **Eleven crafted breakages**, each on its own copy, each caught by name:
  the image's mount removed, made writable, widened to the directory or
  renamed, or joined by a file from outside `config/static/homepage`; the
  image deleted; the stylesheet naming another host, importing one, or
  naming the image by a relative path or another name; the image left out of
  `STATIC_READS`. Two benign variants passed, 100 OK and no FAIL: the image
  named in single quotes with a query string, and another host's address in a
  comment.

Read, not run:

- **docs/08-proxmox.md's sizing**: arithmetic from the guests' own
  measurements and Proxmox's stated defaults (ballooning's 80% target,
  `ksmtuned`'s fifth, the installer's ZFS cache at a tenth of memory). There
  is no Proxmox host here.

## 7d. The Security group — what was run, 2026-10-13

The Security group was proved on scratch copies of this tree and its siblings,
never the repositories, with a test `.env` made as §7b's was. CrowdSec v1.8.1
ran offline as `gw-crowdsec`, from what its image ships, since this host
cannot reach the hub: its `crowdsecurity/linux` collection, the GeoLite2
databases, and a machine registered locally. Homepage v2.4.0 ran from the
Compose model, on stand-ins for its external networks and volumes. What each
showed is in the §5 row it supports; this is the list, with what was only
read.

Run:

- **Before the change**, `validate.sh` through the contract harness: exit 0,
  100 OK, as §7c left it.
- **The alerts.** Failed SSH logins written to a file CrowdSec tails gave one
  `ssh-bf` alert with the scenario in simulation and three without, from
  sources in Russia, Germany and Hong Kong, enriched with their country and
  network; then a ban by hand and three imported. `cscli alerts list -o json -l
  0 --since 24h` held all six, the simulated one flagged, each with its kind;
  `cscli metrics show decisions -o json` counted three bans from `crowdsec`,
  one from `cscli` and three from `cscli-import`.
- **`crowdsec-summary.sh`.** `--seed` wrote the placeholder, and again left
  it; a run wrote 3 detections, 1 in simulation, 0 AppSec blocks and 7 bans,
  the scenarios, sources and newest detections. With `gw-crowdsec` stopped it
  exited 1, naming why, and left the summary as it was, with no file beside it.
- **Homepage**, as nobody on a read-only root, with the volume read-only at
  `/app/public/security`: each of the four tiles read the summary through
  Homepage's own proxy, 200, and `/api/services` gave the browser each
  widget's mappings and refresh alone, no address. A summary replaced by a
  rename was served at once. Started with no summary, the CrowdSec tile read
  404, and still did once the placeholder was seeded, until Homepage
  restarted; then the placeholder, then the next summary.
- **In Playwright's Chromium**, at 390, 1280 and 1920 px: the Security group
  between Gateway and Servers, four tiles to a row from 1280 and one on a
  phone, no sideways scroll, and no request to any host but
  `admin.${DOMAIN}`.
- **`smoke.sh`'s new block**, its probe run in that Homepage and its verdict
  fed what came back: 4 tiles read, 2 minutes old, passed; an hour old, and
  404s, each failed by name; a dashboard with no Security group, silent.
- **`validate.sh` as changed**: exit 0, 100 OK, no FAIL.
- **Twelve crafted breakages**, each on its own copy, each caught by name: a
  widget asking the LAPI, given basic auth, a header or a method; the volume
  mounted writable, as a bind of another directory, or another volume in its
  place, or not at all; `host-prep.sh` not seeding it or not making it;
  `schedule.sh` not starting the timer; a Security tile linking to a name no
  router takes. Two benign variants passed, 100 OK and no FAIL: no Security
  group at all, and another refresh interval.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0: clean, and no style
  note more than `dev` had.

Read, not run:

- **AppSec's alerts as `waf`.** The kind is taken from `cscli alerts list
  --kind` at v1.8.1; the offline CrowdSec had no AppSec rules to raise one.
- **The timer itself.** `schedule.sh`'s units were read, not installed: there
  is no systemd here.

## 7e. The verification's fixes — what was run, 2026-10-16 and 17

The verification of 2026-10-16 confirmed twenty-one findings here, two of them
one defect, and left two contested. The confirmed ones were to be fixed in one
round. Each fix was proved on scratch copies of this tree and its siblings,
never the repositories, with §7b's contract `.env` set. Docker's daemon was not
running on the host this round ran on, and starting it was not permitted, so on
2026-10-16 nothing here ran in a container. On 2026-10-17, with Docker running,
Authentik, Homepage and Traefik were run from this tree, which closed §7.38 too:
*Run in containers, 2026-10-17* below. *Read, not run* keeps what still was not.
The decisions are in §5's rows, dated; the gap left is §7.39. A review of the
fixes, the same day, found three of the new checks wrong and some of this record
missing; its corrections are below with the rest.

Run:

- **Before**, `validate.sh` at `HEAD` through the contract harness: exit 0,
  100 OK.
- **The personal clients' return paths.** At `HEAD`, linkding's client
  returning to `/oidc/callback`, without its slash, passed with 100 OK. Now
  Actual's at `/openid/callback/`, Ghostfolio's at `/api/oidc/callback` and
  linkding's at `/oidc/callback` each fail by name, the path the app builds
  beside the one the client allows, as Wallos's named one does. Ghostfolio
  given `OIDC_CALLBACK_URL` is held to that: the right path passed and a wrong
  one failed. An image the check does not know is noted, and the OK line then
  claims no return path.
- **The dashboard's checks**, each crafted breakage on its own copy, at `HEAD`
  and now: a Security tile given `siteMonitor` or `ping`; a mapping given
  `target`; `host-prep.sh`'s seed, `schedule.sh`'s `enable --now` and the
  unit's `ExecStart` each commented out; a stylesheet asking another host
  through `URL(`, `image-set(`, `-webkit-image-set(`, `u\72l(` and `@IMPORT`.
  At `HEAD` all eleven passed, 100 OK; now each fails by name. Benign
  variants, each 100 OK and no FAIL: the volume's line with a trailing
  comment, which `HEAD` failed; the seed's with one; `URL( "/images/…" )` and
  an `image-set()` naming the served image; and §7d's two, no Security group
  at all and another refresh interval.
- **`cache-report.sh`** on a crafted `access.log` of Squid 7.2's own lines, a
  stand-in answering for `docker`, under mawk. At `HEAD` five refusals and
  three connections that sent no request made 3 tunnels and 10 plain
  requests, 8 of them "fetched from upstream", four clients using the proxy,
  and two refused LAN addresses among the cacheable origins. Now 1 tunnel, 4
  plain requests of which 2 came from the cache, 5 refused and 3 never a
  request; one client, and the two refused sources listed apart with the last
  address each asked for. A request that went upstream and failed still
  counts as fetched, and its origin as cacheable: one of those 2 is
  `TCP_MISS_ABORTED/503` to `ftp.example.org`. The report counts what Squid
  asked of the internet, not what came back, so that was left as it is.
- **`adguard-filters.sh`** with no credentials in `.env` and stdin closed,
  stand-ins for `docker` and `curl`: at `HEAD` it posted
  `{"name": "", "password": ""}` to `/control/login` and blamed the wizard's
  account; now it asks AdGuard nothing and exits 1, saying why.
- **`restore.sh`'s exit message**: its own `restore_exit` and traps, with a
  restore's state file present, sent SIGINT, SIGTERM or SIGHUP as a process
  group. At `HEAD` each killed it with nothing said; now it exits 130, 143 or
  129, saying where the old database is and how a second run resumes.
- **The summary timer**: `systemd-analyze verify` (systemd 255) passed the
  unit with `AccuracySec=1s`, and `calendar` reads `*:0/2:30` as
  `*-*-* *:00/2:30`.
- **Homepage's health check**: the command in `stacks/observability.yaml`,
  run by dash against a stand-in answering `/api/healthcheck` and
  `/api/revalidate`, busybox's `wget` options mapped onto curl, and a new
  directory for `/tmp` at each start. A start's first check rebuilt the page
  once and its later checks did not; the next start rebuilt it again; a
  rebuild that failed left the check passing and was made at the next one;
  and a Homepage not answering failed the check, with no rebuild asked. Its
  timeout is ten seconds now, not five, for the two requests a start's first
  check makes.
- **The Latest tile**, in Playwright's Chromium: rows drawn with Homepage
  v2.4.0's own `dynamic-list` markup (`src/widgets/customapi/component.jsx`),
  compiled stylesheet and Manrope font, read from its image's layers, in a
  column 287 px wide, reproduce the verification's 1280 px screenshot line for
  line: the simulated row and its age on two lines each, the others on one.
  There, the summary code's Latest names for every one of the hub's 786
  scenarios, simulated and not, sat on one line beside "59 minutes ago". A
  crafted summary of five alerts wrapped four of its five rows at `HEAD`, and
  none now.
- **`re.split`'s `maxsplit` by keyword** in the reading of keepalived's
  configuration: Python 3.13.16 warns `'maxsplit' is passed as positional
  argument` for the old form, and splits the same line the same way, with
  nothing said, for the new.
- **The review's three**, each on its own copy, before its correction and
  after. An `@import` with no space before its string, which Chromium
  fetches (the review's run): `@import"…"`, `@IMPORT'…'` and
  `@import/**/"…"` passed with 100 OK, and now fail naming the address. The
  unit's `ExecStart` given a trailing `  # …` passed with 100 OK, though
  systemd hands the `#` and what follows to the command (systemd 255's
  `systemd-analyze verify` read `Type=oneshot # …` whole and refused it); it
  now fails, as it did at `HEAD`, and so does one commented out with `;`. An
  `image-set()` naming the served image with a `type("image/jpeg")` hint
  failed, naming `image/jpeg`, and now passes, while one naming another host
  beside a `type()` fails. The dashboard's breakages and benign variants
  above gave the same results again. And the OK line now says security.txt's router takes
  its path on both names, not that it answers on the apex.
- **`validate.sh` as changed**: exit 0, 100 OK, no FAIL, with the three VM
  siblings and the standby as copies of their checkouts as they then stood.
- **`bash -n`, and `shellcheck -x -S warning`** 0.11.0 on each changed script:
  clean, and no style note more than `HEAD` had.

Run in containers, 2026-10-17, with Docker 29.8.2 and Compose 5.6.0 on the
same host, whose kernel boots with `ipv6.disable=1`. Each from a scratch copy
of this tree with the contract `.env`, and removed afterwards. Authentik and
Homepage ran under Compose, their networks, volumes and containers renamed
by a test-only override, on bridges made as `host-prep.sh` makes the Pi's,
with `--ipv6=false` and `gw_identity` internal; Traefik and the offline
CrowdSec ran as plain `docker run` containers named `pxgateway-*`:

- **Authentik's IPv4 listeners.** 2026.8.3, from the docker.io copy of the
  pin (index `sha256:ab9b4e8c…`, the same digest as on GHCR), with Postgres
  18.6, from `stacks/identity.yaml` as it stands. The server and the worker
  were healthy about three minutes after the start, RestartCount 0, and
  still so a minute and a half later; the server listened on `0.0.0.0` at 9000, 9443 and 9300,
  the worker at 9000 and 9300, and `/-/health/ready/` and `/-/health/live/`
  answered 200 over IPv4. With `HEAD`'s file, without the three variables, on
  fresh volumes: the server logged `starting server server [::]:9000` and,
  about three minutes later, `Address family not supported by protocol (os
  error 97)` for all three of its `[::]` listeners, then shut down, and was restarted by Docker twice in four minutes, answering
  nothing on 9000; the worker logged `worker has exited` and sat
  `Up (unhealthy)` with RestartCount 0.
- **Homepage across real restarts.** v2.4.0 with the health check from
  `stacks/observability.yaml`, started with `config-render` and
  `dashboard-socket-proxy` by `docker compose up`. The page's `__NEXT_DATA__`
  carried `initialSettings` with the title Gateway and the layouts of
  Containers, Gateway, Security and Servers 16 seconds after the start (at 11,
  still the defaults); after a plain `docker restart`, at 11 seconds (at 6,
  the defaults); and after its `next-server` was sent SIGKILL from the host
  and Docker's restart policy started it again (RestartCount 1), at 11 seconds
  (at 5, the defaults). Docker ran the check every 5 seconds until it
  first passed and every 30 after, so the rebuild came with the first passing
  check, 5 to 10 seconds in, and the settings held at every look
  after it, 5 seconds apart for well over a minute each time. One EROFS
  warning per start, three in the container's three starts, and none from the
  checks between; `/tmp/revalidated` was new at each start. A reboot was not
  run.
- **The Latest tile in Homepage itself**, at 1280 px in Playwright's
  Chromium, with summaries `crowdsec-summary.sh` wrote (a scratch copy, its
  container and volume names changed). From an offline CrowdSec v1.8.1
  whose own sshd scenarios raised four `ssh-bf` alerts and a simulated
  `ssh-bf_user-enum` from a crafted `auth.log`: each of the five rows on one
  line, 24 px high, beside "16 minutes ago". With five crafted alerts naming
  long hub scenarios, two simulated, handed to the script's
  `cscli alerts list` by a stand-in: each row on one line beside "57 minutes
  ago" to "2 hours ago", where `HEAD`'s script made the same alerts into
  rows of two and three lines, 40 to 56 px, every one wrapped.
- **Traefik's internal services in the access log** (§7.38, now closed by
  §5's row). Traefik v3.7.14 on this tree's rendered static and dynamic
  configuration, the CrowdSec plugin from a local clone of v1.7.1 and ACME
  pointed at nothing, asked from an address inside `LAN_SUBNET`: Homarr's
  `/api/mcp` and a request with an `Authorization` header, both 418 from
  `homarr-refused`; `/ping` on 8081; a redirect from port 80; a 404 for an
  unknown host as the control; and `traefik healthcheck --ping` by hand,
  beside Docker's own health check. As the template was, only the 404 was
  logged. With `addInternals` alone, the two 418s, the redirect, the 404 and
  every ping, the health checks' among them. With `addInternals` and the
  `ping` entry point's `observability.accessLogs: false`: the two 418s as
  `homarr-refused@file`, the redirect as `web-to-websecure@internal` and the
  404, and no ping, through two of Docker's health checks. The changed
  template, rendered and run the same way, gave the same four lines.
- **`validate.sh` with all of it**, on a fresh scratch copy beside copies of
  the four siblings as they stood on 2026-10-17, uncommitted fixes included,
  `STANDBY_REPO` the copy of selfhost-gateway-failover: exit 0, 100 OK, no
  FAIL, and the nine notes of 2026-10-16, the keepalived templates' comparison
  among the OKs. `bash -n` and `shellcheck -x -S warning` 0.11.0 on every
  script changed since `HEAD`: clean, with the one style note `HEAD` had too
  (SC2001, `validate.sh` line 363).

On 2026-10-17 too, read, not run: **the standby's own statements**, from
selfhost-gateway-failover's fixes. Its smoke test's budget is now 380,000
rules and its lists measure about 320,000 (318,975 on 2026-10-16), in §5's
standby row, §8's OOM row and docs/07-standby.md; and keepalived 2.3.3 checks
a script's ownership and mode only when it would run it as root
(`lib/notify.c` at v2.3.3, `check_script_secure`, which sets
`need_script_protection` only for a script run as uid or gid 0, or one setuid
or setgid root), so not as `keepalived_script`: §8's row on a dropped track
script, its docs/07-standby.md row, and the comments in `keepalived.conf.tmpl`
and `failover-setup.sh` now say so, in the failover repository's words.

Read, not run:

- **The timer's firing**, and the three scripts above against a real Squid,
  AdGuard and restore: stand-ins only.
- **A reboot** of the Pi with Homepage on it, though Docker's restart policy
  starting it, which a reboot also relies on, was run.

Not fixed:

- **53 beside 80 and 443 in the anti-publish drop** (contested). The change
  proposed would refuse a routed segment's DNS too, which docs/09-iot.md says
  works with no change on the Pi while `IOT_SUBNET` is unset, since such a
  source is outside `lan_nets` as the internet is; and docs/09-iot.md already
  lists AdGuard among what a source outside the LAN is offered. Refusing
  non-private sources alone would keep that working, but it is a new rule
  wanting its own packet walk, not a fix: §7.39.

## 7f. Three pins moved — what was run, 2026-10-17

`make check-tags` reported Traefik v3.7.15, Authentik 2026.8.4 and Homepage
v2.5.0 newer than their pins on 2026-10-17, each the newest stable release,
each publishing linux/arm64; §5's rows say what was read in each. They were run
on the host of §7e, Docker 29.8.2 and Compose 5.6.0 on a kernel booted with
`ipv6.disable=1`, from a scratch copy of this tree with the contract `.env` and
`AUTHENTIK_TAG=2026.8.4`, and removed afterwards. Authentik and Homepage ran
under Compose, renamed by a test-only override (networks and volumes `b4g_*`,
containers `b4g-*`) on bridges made as `host-prep.sh` makes the Pi's, the GHCR
images from their docker.io copies, whose index digests are GHCR's own. Traefik
ran by `docker run` with `stacks/core.yaml`'s labels, health check and
`no-new-privileges`, on a stand-in LAN, `192.168.0.0/24`, whose gateway,
192.168.0.241, asked as a LAN client, and on the renamed edge and socket
networks, beside docker-socket-proxy v0.5.0 on this repository's template. Its
static configuration was the rendered one with three test-only changes: the
CrowdSec plugin v1.7.1 as a local plugin, from the module proxy's source
checked against sum.golang.org with its two dependencies from their own checked
modules; ACME pointed at nothing; and the Docker provider on the renamed edge
network, held to the run's containers.

Run:

- **Traefik, both tags side by side**, on the same rendered tree with Authentik
  2026.8.4 behind it: each healthy, with 38 routers, 38 services and 16
  middlewares, all enabled and none with an error, and `Plugins loaded` for
  `crowdsec`; at warning and above, Traefik's own log held the
  `encodedCharacters` advice and the ACME stand-in alone, and the plugin's only
  the LAPI it could not reach, on both. §7e's probes again: Homarr's `/api/mcp`
  and an `Authorization` header 418, logged as `homarr-refused@file`; port 80's
  redirect logged as `web-to-websecure@internal`; the 404 control logged;
  `/ping` on 8081, `traefik healthcheck --ping` by hand and Docker's health
  checks not logged. A search on `search.` with no session drew Authentik's
  redirect and no line; the same on `mediahub.` was logged, query and all. From
  172.28.0.1, outside every allowlist, `lan-only` answered 403 over HTTP/2. A
  CONNECT over HTTP/1.1 to `mediahub.`, and over HTTP/2 to `mediahub.`,
  `traefik.` and an unknown host: 404, 404, 405 and 404 on v3.7.14, each
  logged; 501 four times on v3.7.15, none logged. Neither tag's HTTP/2 SETTINGS
  offered `ENABLE_CONNECT_PROTOCOL`. A WebSocket upgrade over HTTP/1.1 to
  Authentik's `/ws/client/` through v3.7.15: 101. The access log's field names
  were the same on both.
- **Authentik's client address.** Through v3.7.15, a forward-auth request
  carrying `X-Forwarded-For: 198.51.100.7` and a request to `auth.` carrying
  `198.51.100.8` were both logged by 2026.8.4 with `remote` 192.168.0.241, the
  client that sent them.
- **Authentik over 2026.8.3's data.** 2026.8.3 from empty volumes, healthy in 2
  minutes 42 seconds with every blueprint applied, then 2026.8.4 recreated over
  its database: `No migrations to apply`, 777 rows either way, healthy 43
  seconds after the recreate, RestartCount 0; `/-/health/ready/` and
  `/-/health/live/` 200 over IPv4, 9443 and 9300 answering; the server
  listening on `0.0.0.0` at 9000, 9443 and 9300, the worker at 9000 and 9300.
- **Authentik from empty volumes**, twice: healthy 2 minutes 38 seconds after
  the first start, RestartCount 0, and the worker applied all 34 blueprint
  instances, `access.yaml`, `enrollment.yaml` and `require-mfa.yaml`
  successful. Then `authentik-blueprints.sh`, from the scratch copy, pointed at
  the renamed project: `--check` named the enabled bootstrap blueprint and
  `akadmin`'s missing second factor; `--force` disabled the first and applied
  all three blueprints in 46 seconds, "Authentik matches the blueprints";
  `--check` again named `akadmin` alone, as on any first install before that
  account signs in. `make smoke`'s outpost block, verbatim but for the names:
  all thirty forward-auth hosts sent to sign in at `auth.`, with no session,
  with the cookie's signature altered, which was replaced, and with the cookie
  as issued, which was kept. The six OpenID clients sign RS256 with claims in
  the ID token, each with a JWKS of one RSA key; the thirty proxy providers are
  `forward_single` with no signing key; the embedded outpost serves all thirty
  at `https://auth.home.contract.dev`. Against 2026.8.4's
  `blueprints/schema.json`, 2026.8.3's but for its title, the three blueprints
  validate with their tags let through, but for what the schema cannot say: the
  `authentication_flow: null` every provider states (§5), which it types as a
  UUID string and Authentik takes as no flow.
- **The first-start race.** On both fresh starts of 2026.8.4, Authentik's own
  `default/flow-oobe.yaml`, which the worker queues twice at a first start, as
  every blueprint on either version, deadlocked in Postgres
  (`deadlock detected`, updating `authentik_flows_stage`) against its own
  second application, after the first had applied it in one transaction. Its
  instance then reads `error` with the file's hash recorded, so the hourly
  discovery leaves it until the file changes; the initial-setup flow is whole,
  its three stages bound. Two fresh starts of 2026.8.3 did not show it: the
  first applied everything within five minutes, the second applied that file
  twice, eight minutes apart, both clean.
- **Without the IPv4 listeners**, 2026.8.4 on fresh volumes with the three
  `AUTHENTIK_LISTEN__*` lines taken out of both services: the server logged
  `starting server server [::]:9000` and, two and a half minutes later,
  `Address family not supported by protocol (os error 97)`, shut down, and was
  restarted by Docker fifteen times in nine minutes, answering nothing on 9000;
  the worker logged `worker has exited` every five seconds and sat
  `Up (unhealthy)` with RestartCount 0, as 2026.8.3 did (§7e).
- **Homepage, both tags**, on the same Compose model and summary: each healthy
  with the page's settings, title Gateway and the four groups' layouts, at the
  first passing check, 21 seconds in on v2.4.0 and 18 on v2.5.0, with
  `/tmp/revalidated` written then and one warning: v2.4.0's
  `EROFS ... open '/app/.next/server/pages/en.html'`, v2.5.0's
  `ENOENT ... mkdir '/app/.next/server/route-cache'`. On v2.5.0 a
  `docker restart` brought the settings back in 10 seconds, and a SIGKILL of
  `next-server`, which Docker's restart policy answered (RestartCount 1), in
  11, each with a new marker and one more warning. On both: `Host`
  `admin.home.contract.dev` and `homepage:3000` 200, `evil.example` 400, page
  and `/api/healthcheck` alike; the banner 200, 55,311 bytes, the file's own
  SHA-256; `custom.css` with its `#information-widgets::before` rule; the
  summary 200 to either `Host`, and a summary replaced by a rename served at
  once; a file written into `/app/public/security` after the start 404, and
  still 404 five seconds on; the four Security widgets read through
  `/api/services/proxy`, 200. On v2.5.0 their tiles carried mappings and
  refresh but no address; `/api/mcp` answered 404, and the new
  `/api/widgets/customapi` 400, "Missing Custom API URL", a route v2.4.0
  answers 404; and from Homepage's own network namespace, through
  `dashboard-socket-proxy`, the list and one-shot stats answered 200 and
  inspect, logs, streamed stats, archive, create, images and info 403.
- **The dashboard in a browser**: v2.5.0 in Playwright's Chromium at 390, 1280
  and 1920 px, its container tiles pointed at the run's containers (test-only):
  the banner first, 350 by 117 px, 1208 by 240 and 1720 by 240, no sideways
  scroll and no request to another host; the Security group populated from a
  summary `crowdsec-summary.sh`'s own code wrote from crafted alerts with long
  hub names, two of them simulated, every row of the four tiles one line, 24 px
  high; each running container's state on its tile.
- **`validate.sh`** on a scratch copy of this tree with the contract `.env`,
  beside the three VM repositories and selfhost-gateway-failover as their
  `HEAD`s: exit 0, 101 OK, no FAIL and eight notes, one fewer than §7e's
  because the socket proxy's image was on the host to compare its template
  with.
- **`check-tags.sh`**: Traefik, Authentik (from `.env.example`) and Homepage
  current; Dozzle v11.3.2 newer, which these three moves leave.

Read, not run:

- **HTTP/3**: v3.7.15's CONNECT refusal sits in the handler HTTP/3 reuses; no
  HTTP/3 client was run.
- **A sign-in**, so neither an OpenID client's ID token from PyJWT 2.15.1 nor a
  code exchange over the outpost's new HTTP/1.1 backchannel; the discovery
  documents, the keys and the redirect to sign in were.
- **arm64**: every image ran on amd64; the arm64 ones were read from their
  registries' indexes.
- **Uptime Kuma's tile**: no Kuma ran, so its widget answered 500, as it does
  with Kuma down; its files are unchanged at v2.5.0.

## 7g. Dozzle's agent, Dozzle v11.3.2, and Grafana and Loki weighed — what was run, 2026-10-17

The request was for a Dozzle agent on the media VM, for a judgement on
Grafana and Loki, and for every pin at its newest release. Run on the test
host, with this checkout's and selfhost-media's own files:

- **Dozzle v11.3.2 as the hub, on this stack's own definition**, from
  `stacks/observability.yaml` by Compose's `extends`, beside
  `docker-socket-proxy` from `stacks/core.yaml`, on renamed networks:
  healthy; `/api/setup` reported `windowOpen`, `canWrite` and
  `canWriteUpdates` false; the account, the config (actions, the update
  schedule, its time, `updateContainers`), agent add and removal, the
  certificate, restart and auth routes answered 403. Recreated without
  `dozzle.yml`, the window opened and the certificate route answered 200.
- **The agent and its pair.** Dozzle v11.3.2 at both ends, an Ed25519 pair
  made by `openssl` as `dozzle-pair.sh` makes it. The hub listed the
  agent's containers, streamed a container's log, charted it and inspected
  it, environment names alone; `agent-test` with the pair connected and
  named the agent and its release; with the image's own pair, or another,
  it was refused; a TLS client holding no certificate got the agent's
  alert "certificate required", one holding another pair "unknown ca".
  What the agent asked of Docker, through a proxy logging every request, is
  what selfhost-media's policy allows, and a hub with actions and the shell
  on was refused every write there (selfhost-media AGENTS.md section 8).
- **`dozzle-pair.sh`**, in a scratch copy: it filled the empty lines of an
  `.env` and kept it 600; a second run left the pair; an `.env` without the
  lines had them appended; one half alone was refused, exit 1; `--renew`
  replaced the pair; the pair it made passed `validate.sh`'s check.
  ShellCheck 0.11.0 found nothing.
- **`host-prep.sh`'s writer**, alone: root's directory 0700, certificate
  0644, key 0600, the key matching the certificate; a second run wrote
  nothing; a key set to 0644 was put back; a `.env` without a pair removed
  both files.
- **`make validate`**, `run-gw.sh` against copies, selfhost-media from its
  worktree with the agent: with no agent and no pair, and with
  `DOZZLE_REMOTE_AGENTS` naming the media VM, `logs` in `MEDIA_PROFILES`
  and the pair in both `.env` files, each exit 0, with "no Dozzle pair and
  no agents", or the pair "until 2031-10-17" and one agent, and the media
  VM's agent "on this hub's release, named in DOZZLE_REMOTE_AGENTS with its
  monitor and this .env's pair". Seventeen crafted breakages each
  failed: the pair differing between the two `.env` files, the agent
  running and not named, named while `MEDIA_PROFILES` leaves `logs` out, a
  named port no agent publishes, an agent on another release, no port
  monitor, agents named with no pair, half a pair, a key that is not
  base64, a key that is not the certificate's, an entry that is not
  `host:port`, an agent in `100.64.0.0/10`, `DOZZLE_KEY_PEM` in Dozzle's
  environment, the pair's bind without `create_host_path: false`, a stale
  label, a `DOZZLE_REMOTE_AGENT` that is not `.env`'s and a `DOZZLE_CERT`
  naming another path, each with its own line; the media VM's profiles
  without `logs` while `MEDIA_PROFILES` names it failed on the profiles'
  comparison, as it should. A pair with ten days left passed with a note.
  ShellCheck 0.11.0 found nothing at warning level in the five scripts
  changed.
- **Grafana and Loki, measured.** Loki 3.7.8 as a single binary on its
  filesystem store (the image's own `local-config.yaml`), Grafana 13.2.4
  with Loki provisioned as its source, and Alloy v1.20.1 shipping every
  container's log on the test host through Docker's socket: after nearly
  ten minutes, 15,019 lines and three queries through Grafana's data-source
  proxy, Loki held 89 MiB, Grafana 203 MiB and Alloy 63 MiB, about 355 MiB;
  their images were 211 MB, 1.94 GB and 946 MB. Loki's own documentation
  says Promtail reached its end of life on 2 March 2026
  (`docs/sources/send-data/promtail/_index.md`, read from `main`). The
  newest releases were read from Docker Hub's tags on the day.
- **End to end, on the test host:** Dozzle from this checkout's
  `stacks/observability.yaml` by `extends`, its pair written by
  `host-prep.sh`'s own code into `/etc/selfhost-gateway/dozzle-pair/`
  (root's, 0644 and 0600), bound read-only, healthy and logging "Loaded
  custom dozzle certificate and key" from `/run/dozzle-pair/`, dialling
  selfhost-media's agent started from that repository's `stacks/logs.yaml`.
  `make smoke`'s new block, cut from the script: the agent accepted the
  pair, "on v11.3.2"; an agent named at a port nothing answers failed,
  connection refused; with another pair in the hub's files, the agent
  failed it at the handshake; put back, it passed. `docker compose up` with
  the pair unchanged kept the container, and with another certificate in
  `.env` recreated it, by the label.
- **A second reading, by a reviewer who wrote none of it**, found the
  docs saying `validate.sh` held Dozzle's shell off while it checked only
  that the key was set: with `"true"` it passed, and the `none` provider
  would have shown every variable's value to every caller. Now it fails
  any value of `DOZZLE_ENABLE_SHELL` or `DOZZLE_ENABLE_ACTIONS` but
  `"false"`. It also found the media VM's logs open to whoever reaches
  Dozzle, now §7.41; a false OK, "and this .env's pair", with no media
  `.env`; two FAILs naming faults that were not there without PyYAML; an
  expiry message that could never print, the handshake failing first; the
  release held equal while the agent was off, on a reason Dozzle does not
  give; webhooks said to go nowhere; entries with a quote read three ways;
  `dozzle-pair.sh`'s fixed staging name, and `.env` left root's under
  sudo; and `make smoke` trusting `agent-test`, which reads the files as
  they are now and reports at Info alone. Each is changed as the rows and
  §7.40 and 7.41 now say. Run on copies with the contract's `.env`
  files: 103 OK and no FAIL with the agent off and on; twelve crafted
  breakages each failed or noted as meant (the shell `"true"` and
  `"False"`, actions `"true"`, a pair expired ten days, one valid from
  tomorrow, a quote and a `;` in a name, no media `.env`, the agent's
  release apart while off, passing, and while on, failing, and on
  selfhost-media's side the two pairs); without PyYAML, notes and no
  false FAIL. `dozzle-pair.sh` ran past a leftover `.env.dozzle-pair`,
  kept a `.env` of uid 1000 at 1000:1000 under root, and wrote through a
  symlinked `.env`, keeping the link. The smoke block, cut from the
  script, against a stand-in hub at `DOZZLE_LEVEL=warn` and an agent:
  passed, where the old block failed the agent for want of the Info
  line; failed a key at 0644, the files holding another pair, and a hub
  created on another pair's label while `agent-test` passed.
- **Not run:** the agent on the media VM with Proxmox's firewall around it,
  the hub on the Pi dialling it, and the setup env step on a fresh
  checkout.

## 7h. Dozzle kept apart — what was run, 2026-10-17

Isolating Dozzle was chosen over recording its exposure (§7.41). Each
part below was run on the test host from this tree's own files, Docker
29.8.2, Dozzle v11.3.2, docker-socket-proxy v0.5.0's HAProxy 3.4.2, Traefik
v3.7.15 and Vector 0.59.0.

- **Which network gives a container its default route.** Three networks, a
  container joined to them in two orders and one by Compose: the default
  route was the lexically first network that is not internal each time,
  whatever the order. So `gw_logs` is internal, and Traefik's and Kuma's
  traffic leaves by `gw_edge` as before; Traefik, on `gw_edge`, `gw_socket`,
  `gw_security` and `gw_logs` in the run below, routed by `gw_edge`'s
  gateway.
- **What Traefik and Vector ask the shared proxy for**, through a copy at
  `LOG_LEVEL: info` with this checkout's template, over two runs with a
  labelled container, one with `traefik.docker.network`, a container
  started and stopped, and the streams closed to log them: `HEAD /_ping`,
  `/version`, `/events`, `/containers/json`, a container's `json` and
  `logs`, nothing refused, and no `/info`, `/networks` or stats. So `INFO`
  is 0 and the block keeps no `stats`. `NETWORKS` is 0 as well, after both
  sources were read for it: only Traefik's Swarm provider lists networks.
- **Dozzle and its proxy from `stacks/observability.yaml`**, by `extends`, on
  `gw_logs` and `gw_dozzle` made as `host-prep.sh` makes them, with the pair
  in `/etc/selfhost-gateway/dozzle-pair/`: healthy, its proxy with no
  network, Dozzle's `/run/dozzle` and pair read-only. Through a copy of the
  policy at `info`, while the event stream, a log stream, inspect and the
  log histogram were asked and the streams then closed: the list, a
  container's `json`, `logs` and `stats`, `/events`, `HEAD /_ping`, `/info`
  and `/version` answered 200, and only `/system/df` and an image
  inspection, which Dozzle logs at Debug or not at all, 403. Actions and
  prune answered 404, as they do with actions off.
- **Who reaches it.** A container on `gw_logs` got `/healthcheck`. From
  `gw_edge`, the name did not resolve and the address timed out; from
  `gw_socket`, the name did not resolve and the address was unreachable.
- **Its agents.** An agent with the pair, published on the test host, was
  dialled over `gw_dozzle`: the hub's event stream carried that host's
  containers beside its own, with stats.
- **Traefik's route.** Traefik, through the shared proxy as narrowed, built
  router `dozzle` enabled on `chain-admin@file` and service `dozzle` at
  Dozzle's `gw_logs` address, which answered it 200.
- **`make smoke`'s blocks**, cut from the script, against that: the setup
  window shut, Dozzle on `gw_logs` and `gw_dozzle` alone and reached from
  neither old network, its proxy running this checkout's policy, and each
  read served and each write refused. They failed a proxy started on another
  policy, Dozzle joined to `gw_edge` by hand, with its alias and without,
  and a proxy allowing everything, whose stop, restart, attach, archive and
  export the probe named.
- **`make validate`**, `run-gw.sh` with the contract's `.env` files, the
  media agent off and on: 105 OK and no FAIL. Twenty-two crafted breakages
  each failed with their own line: Dozzle on `gw_edge`, Homepage on
  `gw_logs`, Vector on `gw_dozzle`, `gw_logs` not internal, Dozzle's
  `DOCKER_HOST` on the shared proxy, the policy allowing `POST`, a `\r`
  before its deny, the socket volume shared with Vector, Dozzle mounting it
  writable, its proxy given a network, `gateway.nft` letting `gw-dozzle`
  reach 443, without its drop, and without 2375, an agent at another
  address and at another port, a remote host at another port and address,
  Kuma off `gw_logs`, Homepage's Dozzle tile asking Dozzle for its status,
  `INFO` on, `stats` kept in the block, Dozzle's Traefik network
  `gw_edge`, and Traefik off `gw_logs`. ShellCheck 0.11.0 finds what it found
  before.
- **`gateway.nft` in a kernel.** Rendered with the contract's `.env` and
  loaded, with `geo.nft`, into a network namespace standing in for the Pi,
  with veths named `gw-dozzle`, `gw-edge` and `eth0` and a LAN namespace
  holding the three VMs, another host, the router and an internet address,
  each listening on 7007, 2375, 8080, 443 and 53. From `gw-dozzle`: the VMs
  answered on 7007 and 2375, and the VM's 8080 and 443, the other host's
  7007, the router, the internet's 443 and 53 and a ping to a VM did not.
  From `gw-edge`, the control: the other host and the internet answered, the
  router did not.
- **Uptime Kuma itself**, its pinned rootless image read-only with every
  capability dropped, on a network like `gw_edge` and an internal one like
  `gw_logs`: healthy, its default route on the first, reaching Dozzle on the
  second and a service on the first, while a container on the first alone
  could not resolve Dozzle.
- **A second review**, by a reader who wrote none of it, found eight things:
  Dozzle's proxy at `maxconn 64`; `make reload` moving the containers before
  loading the rules that admit them; smoke counting a 500 as unreached; three
  ways past the new checks; the host left out of who reaches Dozzle; and
  stale or loose words. Each fix was run as below.
- **Dozzle's proxy under load.** Dozzle and its proxy as in the stack, 27
  containers running, and the event stream and host pages held open by a
  client on Dozzle's network. At `maxconn 64` the event stream and one host
  page fitted, and the second filled it: a new ping through the proxy timed
  out at 10 s and `/dozzle healthcheck` exited 1, as the review found;
  closing the pages recovered it, the stats streams still held. At 4000, six
  host pages, about 190 connections: the ping answered in a millisecond and
  the health check passed each time. HAProxy 3.4 asks about 8,000
  descriptors for 4000 and will not start under a lower hard limit; the
  image's entrypoint raises the limit to 10,000 for it, and a soft limit of
  1,024 under a higher hard one, as Docker gives containers, started
  cleanly. The shared proxy has always asked the same.
- **Smoke's probe of Dozzle's neighbours**, with Dozzle on a network and its
  proxy stopped, so `/healthcheck` answered 500: the old probe counted that
  unreached and the new one reached, by name and at its address; from a
  network Dozzle is not on, neither did. Its checks of the pair's files and
  of Dozzle's proxy, run by an account with `sudo -n` alone, passed as they
  do for root, failed a key edited and a `.env` holding another, and
  skipped without sudo.
- **`gateway.nft` in a kernel, again**, with `gw-logs` and `gw-dozzle` real
  bridges with bridge netfilter on, as Docker runs them, Dozzle one
  namespace on both and Traefik one on `gw-logs`. Under this tree's rules
  the Pi's own connections to Dozzle's 8080 were dropped at both its
  addresses, while its 3001 on `gw-logs` and 8080 on `gw-edge` stayed open;
  Traefik reached Dozzle across `gw-logs`; Dozzle reached the VMs on 7007
  and 2375 and nothing else. Under `dev`'s, as loaded on a Pi today, the
  host reached Dozzle, Traefik did not, and Dozzle reached no agent: the
  window `make reload` opened before `setup.sh` ran the firewall step first.
  `bridges_unknown` printed `gw-logs gw-dozzle` under `dev`'s rules, and
  nothing under this tree's or with no table loaded.
- **`make validate`**, as above: 105 OK and no FAIL, the agent off and on;
  with PyYAML hidden the Dozzle checks still ran, and the two FAILs were
  PyYAML's own. Seven more breakages each failed with their own line:
  `dozzle.cfg` and `dashboard.cfg` holding comments alone, Squid mounting
  `gw_dozzle_socket` and Vector the dashboard's socket volume under other
  keys, Vector in Dozzle's network namespace, the output drop on `gw-logs`
  removed, and `maxconn 64`. ShellCheck 0.11.0's one new note is SC2329 on
  `bridges_unknown`, which `setup.sh` reaches through a step, as it does
  the 27 functions noted before.
- **Not run:** any of it on the Pi, and an agent on a real VM dialled through
  `gw-dozzle`'s rule.

## 7i. The Pi's first install — what it showed, 2026-10-18

The `make setup` on the Pi, arm64 with Docker on the iptables backend
over nf_tables 1.8.9, from an earlier install's volumes and ruleset: every
step through `schedule` passed, and `make smoke` failed on what the
post-install steps settle, on the router and on public DNS.

- **What §7h left unrun, run on the Pi.** `make smoke` passed every Dozzle
  block: `gw-dozzle` on `gw_logs` and `gw_dozzle` alone and reached from
  neither old network at either of its addresses, its proxy on this
  checkout's policy serving each read and refusing each write, its setup
  window shut, and the shared proxy refusing `/info` and `/networks`. The
  stack step named the three bridges the loaded ruleset lacked, `gw-ddns`
  among them, and ran the firewall step first.
- **The firewall asked twice.** In an install the firewall step proper then
  applied the same rules again and asked for `keep` a second time. Once
  `dmz-setup.sh` has run in the same invocation, the step now skips while
  the rules match, as a reload's does. Its text, run with `dmz-setup.sh` and
  the comparison stubbed: one apply where the rules matched, two where they
  changed in between, one in a reload, none in a dry run; `dev`'s text
  applied twice.
- **The blueprints' apply took 27 minutes**, of `APPLY_TIMEOUT`'s 30, with 22
  of the worker's own first-pass blueprints still queued; the test host's
  takes under two. `APPLY_TIMEOUT` is now an hour.
- **`host-prep.sh` printed each new network's ID and volume's name bare.** It
  now says what it created, and nothing for what exists: run twice against
  Docker 29.8.2, the first run named two networks, one internal, and two
  volumes, and the second printed nothing.
- **The filters step said to wait for AdGuard's wizard** after AdGuard had
  refused `.env`'s account, the wizard long done. It now points at the reason
  printed above it, and docs/01-install.md says how to set a forgotten
  password anew in AdGuard's own file: v0.107.79 keeps each account under
  `users` as a name and a bcrypt hash (`internal/home/auth.go`).
- **Left to the operator, as `make smoke` said:** AdGuard's account in `.env`;
  wg-easy's TOTP and password; `akadmin`'s second factor; the router's
  management narrowed to `ADMIN_SUBNET`; `WG_HOST`'s public A record; and
  the VMs, Proxmox and the DMZ hosts, which no container reached. Their
  `EHOSTUNREACH` means nothing answered at those addresses, `.env.example`'s
  own: no rule under `config/templates/nftables` rejects.

## 7j. Seven pins moved — what was run, 2026-10-22

Seven pins had a newer stable release on 2026-10-22, the six images among them
each publishing linux/arm64: Traefik v3.7.16, the CrowdSec plugin v1.8.1,
Authentik 2026.8.5, Homepage v2.6.0, Vector 0.60.0, Dozzle v11.3.4 and Unbound
1.26.2; §5's rows say what was read in each. The host bouncer stays at
v0.0.36, since v0.0.38 is a pre-release (`BOUNCER_AUDITED` already holds
both). They were run on the host of §7e, Docker 29.8.2 and Compose 5.6.0, from
a scratch copy of this tree with the contract `.env`, under Compose renamed by
a test-only override (networks and volumes `b5g_*`, containers `b5g-*`), and
removed afterwards. Traefik ran as the `traefik` service itself with its ports
dropped and the rendered static configuration changed as in §7f: the plugin as
a local plugin, each tag's module zip checked against sum.golang.org and
identical to its git tag; ACME pointed at nothing; the Docker provider on the
renamed edge network; and, besides, `api.insecure` to count what it built, and
a router of the test's own carrying `crowdsec` alone in front of a static
backend. CrowdSec v1.8.1 stood in as a LAPI alone under the `crowdsec` alias,
holding the rendered bouncer key, since the stack's own needs the hub and the
CAPI, which the test host could not reach; AppSec was therefore unreachable,
which
`crowdsecAppsecUnreachableBlock: "false"` lets through. A stand-in LAN,
`192.168.0.0/24`, whose gateway, 192.168.0.225, inside `admin-only`'s range,
asked as an administrator; 172.28.0.1, the edge bridge's own address, asked
from outside every range.

Run:

- **Traefik v3.7.15 with plugin v1.7.1, then v3.7.16 with v1.8.1**, on the
  same rendered tree: each built 44 routers, 41 services and 18 middlewares,
  the test's two routers and one service among them, every one enabled and
  none with an error, and logged `Plugins loaded.`; v3.7.16 logged no warning
  v3.7.15 did not, and was healthy 6 seconds after a `docker restart`, the
  plugin loaded again.
- **The plugin's stream**, from 172.28.0.1 through the test router, polling
  every 15 seconds. At both tags a ban answered 403 within one poll and its
  deletion 200 again, and a ban deleted and added again between two polls
  stayed 403, since the LAPI never lists the replaced decision as deleted
  (§5, the plugin row). A captcha replaced by a ban between two polls
  answered 200 at v1.7.1 for as long as the ban lasted, and 403 at v1.8.1
  (#406). A decision of type `throttle` answered 200 at v1.7.1 and 403 at
  v1.8.1 (#403), each tag logging `handleStreamCache:unknownType throttle` at
  INFO. A ban on 198.51.100.7 left a request from 172.28.0.1 naming it in
  `X-Forwarded-For` or `X-Real-Ip` answered 200, and a ban on 172.28.0.1 held
  whatever `X-Forwarded-For` it sent. The LAPI listed the bouncer as v1.7.1
  and then v1.8.1.
- **A body without `Content-Length`**, sent over HTTP/2, where Go reports
  what quic-go reports for every HTTP/3 request: POST, PUT and PATCH answered
  403 at both tags; DELETE 403 at v1.7.1, and at v1.8.1 the backend's own
  answer (#386, §8).
- **Forward auth through v3.7.16**, from 192.168.0.225, on `logs.`, `admin.`,
  `pve.` (`chain-admin`) and `api.` (`chain-authenticated`), over HTTP/1.1
  and HTTP/2: with no `Authorization`, an NTLM one and a Negotiate one, each
  was sent to Authentik 2026.8.5's sign-in, and so was a request reusing the
  connection of an NTLM one (GHSA-hrpp-p4fc-wwf8, §5).
- **What v3.7.16 logs**: a CONNECT over HTTP/1.1 and HTTP/2 to `test.`,
  `logs.` and an unknown host answered 501 six times, none logged; a search
  on `search.` drew the sign-in and wrote no line, where a request to another
  router wrote one; `homarr-refused@file`'s 418 and
  `web-to-websecure@internal`'s 301 were logged; the ping entry point logged
  nothing; and each line carried the fields of before.
- **Authentik**: 2026.8.4 from empty volumes was healthy in 171 seconds, and
  `authentik-blueprints.sh --force` converged it in 382 seconds, one apply
  retried after a deadlock. 2026.8.5 over that database found no migration to
  apply, recording only its version, and was healthy in 44 seconds,
  RestartCount 0, the server listening on `0.0.0.0` 9000, 9443 and 9300 and
  the worker on 9000 and 9300; `--check` named only `akadmin`'s second factor,
  and `--force` took 49 seconds. From empty volumes 2026.8.5 was healthy in
  128 seconds and converged in 75; `default/flow-oobe.yaml` raced as at
  2026.8.4 (§8), its instance in error beside 33 successful. Until the
  worker's queue had drained, the embedded outpost answered 404; then
  `make smoke`'s outpost block sent all thirty hosts to sign in all three
  ways.
- **Homepage**: at v2.5.0 with the health check's rebuild dropped, the page
  kept the defaults, "Homepage", until it was rebuilt; with the stack's check
  the title came with the rebuild, and two prerender warnings. At v2.6.0 with
  `/api/healthcheck` alone, the first request after `docker compose up`, a
  `docker restart` and a SIGKILL Docker's restart policy answered read
  "Gateway", and no warning was logged. With each image's preview key in
  `x-prerender-revalidate` and `Host: evil.example`, v2.5.0 answered the
  page, an API route and a public file 200, and v2.6.0 answered 404, 400 and,
  for the public file, still 200 (GHSA-qxcr-4rv3-v23r). At both, `admin.` and
  `homepage:3000` answered 200 and `evil.example` 400, `/api/mcp` 404, the
  `customapi` route 400, the banner byte for byte, `custom.css` with its two
  rules, the Security tiles 200 and Kuma's 500, with no Kuma to ask; statuses
  and stats came through `dashboard-socket-proxy`, which answered v2.6.0 the
  list and one-shot stats 200 and inspect, logs, streamed stats, archive,
  create, images and info 403. In Chromium at 390, 1280 and 1920 px the
  banner's box was 350 by 117, 1208 by 240 and 1720 by 240, the image byte for
  byte, no other host asked and no sideways scroll, and each Security row one
  line.
- **Vector**: 0.59.0 and 0.60.0 each healthy and archiving container logs;
  0.60.0, then 0.59.0, then 0.60.0 took over the access log's checkpoint
  while the log grew across each switch, and its 320 lines were archived once
  each. Found at both and not new: when a container Vector was following
  exited, Vector asked Docker for its logs again and again, each time from a
  whole second before its last line, and that line was archived once per
  answer, under one Docker timestamp: 85 times at 0.59.0 and 128 at 0.60.0
  for a container that wrote three lines and exited ten seconds later. One
  that exited before Vector began to follow it, and a quiet running one,
  showed no repeat. Fixed the same day (§7k).
- **The off-box redaction**: run with Vector 0.60.0 over sample lines (§5,
  the row on Vector), and the pattern of before passed Wallos's
  `id_token_hint` whole.
- **Dozzle**: hubs at v11.3.2 and v11.3.4 healthy on this stack's own
  definition, and `agent-test` reached an agent with the pair. `GET
  /api/hosts//logs/stream` made v11.3.2 exit, "Host parameter not found", and
  its restart policy brought it back; v11.3.4 answered 404 and kept running.
  At v11.3.4 `/api/setup` reported the window shut and the clean-up schedule
  off, and every setup route answered 403 and changed nothing: the config
  route for actions, the shell, the update schedule, `updateContainers` and
  the clean-up schedule, agent add and removal, the certificate, the restart,
  the account and the auth.
- **Unbound 1.26.1 and 1.26.2**, each with the gateway's file and with the
  standby's: `unbound-checkconf` passed all four, and each answered the
  local `alive.gw-health` record and refused `version.bind`, from inside the
  container and from a client on the renamed DNS network. With no upstream
  DNS on the test host, recursion and the health check's `drill` were not run.

Not run: an HTTP/3 client; the stack's own CrowdSec, so no AppSec answer,
and with it neither `appsecQuery:unexpectedStatus` nor the 499 of an aborted
upload; and the plugin's download from `plugins.traefik.io`, which the test
host cannot reach. Under `abortOnPluginFailure: true` a failed download stops
Traefik, every route with it, so on the Pi, before `make reload`, ask for it
and expect 200; while it answers anything else, keep `version: v1.7.1`:

```sh
curl -sS -o /dev/null -w '%{http_code}\n' https://plugins.traefik.io/public/download/github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin/v1.8.1
```

## 7k. Two follow-ups — what was run, 2026-10-22

The repeats §7j found in Vector's archive were taken out, and Traefik now
takes the preview header of Homepage's GHSA-qxcr-4rv3-v23r off every request
(§5, the rows on `container_once` and on `security-headers`). Both were run on
the host of §7e from two scratch copies of this tree, the branch head and the
working tree, each rendered by `config-render` with the contract `.env` under
Compose renamed as in §7j; dockerd ran only for the length of each test.

Run:

- **Vector 0.60.0**, from each copy, with four probes: one line written, then
  exit; the same text written twice; three lines a second apart, then ten quiet
  seconds and exit; and 300 lines at once. At the branch head the third's last
  line was archived 69 times; with `container_once`, once. The others were
  archived 1, 2 and 300 times from both, the twin lines under their own two
  Docker stamps.
- **The cache**, from the working tree: a container that wrote one line and
  exited 30 seconds later, and the three-line one, while another wrote 6000
  lines at once, more than the 5000 keys held: each of the quiet two had its
  last line archived twice, one repeat through, and the 6000 were all
  archived.
- **Traefik v3.7.16**, from each copy, a router of the test's own on
  `chain-internal` in front of a server echoing the headers it received, asked
  from a LAN address: `X-Prerender-Revalidate`, sent as `k1` and in lower case
  as `k2`, over HTTP/1.1 and HTTP/2, reached the server at the branch head and
  never with the change; `X-Forwarded-Proto: https` and an ordinary header
  arrived both times; and `X_Prerender_Revalidate` arrived at neither,
  `aliasHeadersStrategy: delete` dropping it first.

Not run: a Next.js application behind that router. The advisory's bypass needs
the header to arrive, and the echo shows that it no longer does.

## 7l. Three pins moved and the Updates group — what was run, 2026-10-24

Three pins had a newer stable release on 2026-10-23, each publishing
linux/arm64: Homepage v2.7.0, favonia/cloudflare-ddns 1.18.0 and Uptime Kuma
2.5.7; §5's rows say what was read in each. All three were under a day old by
their registries' dates when moved, on the request of that day for
every service's newest release; the Updates group added with them would have
listed each from 2026-10-26. They were run on the host of §7e, Docker 29.8.2
and Compose 5.6.0, from a scratch copy of the working tree with the contract
`.env`, under Compose renamed as in §7j (networks and volumes `b6g_*`,
containers `b6g-*`), and removed afterwards.

Run:

- **Homepage v2.7.0**, from the Compose model with `config-render`,
  `dashboard-socket-proxy`, a seeded summary of CrowdSec and a summary of the
  pins: healthy in 11 seconds as nobody, its first page "Gateway" with the five
  groups' layouts; after a `docker restart`, and after a SIGKILL of its server
  that Docker's restart policy answered, the first request read "Gateway"
  within a second. `admin.` and `homepage:3000` were answered 200 on the page,
  `/api/services`, both summaries and the banner, and `evil.example` 400 on
  each; `/api/mcp` 404, a POST too; the `customapi` route 400; and
  `/_next/image` 404, the container still running. With the image's preview
  key in `x-prerender-revalidate` and `Host: evil.example`, the page answered
  404, an API route 400 and the public files 200, as at v2.6.0. Its proxy is
  registered with `runtime: nodejs`, on Node 24.22.1. Through
  `dashboard-socket-proxy` came each state and one container's one-shot
  figures, now `cpu`, `mem`, `rx` and `tx` by container, while inspect, logs,
  streamed stats, archive, create, images and info answered 403. The nine
  `customapi` widgets answered 200 and Kuma's 500, with no Kuma to ask, and a
  file written into the summary's directory after the start 404. In Chromium
  at 390, 1280 and 1920 px the banner's box was 350 by 117, 1208 by 240 and
  1720 by 240, the image byte for byte, with no other host asked and no
  sideways scroll. Sixty seconds after five page loads, twice each, it held
  161 and 188 MiB, where v2.6.0 held 113 and 126 (amd64). Nothing was logged
  with `warn`, `EROFS`, `EACCES` or `DeprecationWarning`; its errors were the
  probes' foreign `Host` and the tiles' targets, none of them here.
- **`make smoke`'s Homepage probe**, its node script run in that container and
  its age check over what it printed: both groups' tiles read their summaries;
  the same output with an Updates tile aged 50,000 seconds failed as 13 h old,
  and with one tile answering 404 as a summary it cannot read.
- **cloudflare-ddns 1.17.1 and 1.18.0**, each as the stack's own service with
  its profile on, as 65534:65534 on a read-only root with no capability, and
  `api.cloudflare.com`, `www.cloudflare.com` and
  `connectivity.cloudflareclient.com` pointed at a stand-in that served TLS
  under a CA only the test's container trusted: with no record, one was added;
  a proxied one at an old address was patched with `"proxied":true` and the
  fallback notice logged; a current one was left as it was; writes refused
  with 500 were tried four times and logged, the container still up; and a
  token refused with 9109 logged the hint, still up. The two versions agreed
  request for request and line for line, `docker stop` ended every run with
  0 and no DELETE, and `make smoke`'s `ddns_state` read each log alike, `ok`
  with the address or `failed` with its line. 1.18.0's binary was built with
  Go 1.27.3, 1.17.1's with 1.27.1.
- **Uptime Kuma**, §7 item 26: 2.5.6 converged from empty and checked clean;
  then 2.5.7 over that volume was healthy and `--check` clean; a monitor
  renamed with its interval changed, and another deleted, through the UI's
  own events, were named by `--check` (exit 1) and put back, after which
  `--check` and a second converge changed nothing; `--push gateway-backup`
  exited 0 and its newest beat read up, `OK`, a push for a job nothing
  declares exited 1, and `heartbeat.sh`'s read of the newest row worked. From an
  empty volume 2.5.7 converged all 49 objects and checked clean. Inside it ran
  as uid 1000 on Node 22.23.4, with `sudoers` allowing `service nscd start` and
  `stop` alone and "Failed to start nscd" logged as before; its status page
  named 41 monitors by id, name, type and `sendUrl`, with no URL, and every
  heartbeat's message was empty.
- **`check-tags.sh`**, before the pins moved: with no option its output was
  byte for byte the script's of before; `--min-age 3` reported the three as
  waiting (`~`) and every pin current or deliberately held; `--json --min-age 3`
  printed one document of 19 pins, 16 current and 3 waiting, and nothing on
  stderr; `--json` alone gave the three as updates with their Docker Hub dates;
  and a bad option exited 2. GHCR's dating by a configuration's `created`, which
  this host's proxy refuses, ran against stand-in answers.
- **`updates-summary.sh`**, from fake checkouts whose `check-tags.sh` printed
  chosen answers, owned by nobody and by uid 1000: each check ran as its
  checkout's owner with no other group, no capability, `NoNewPrivs` 1 and
  `PATH`, `LANG` and `HOME` alone in its environment. Updates, a major whose
  long name was cut with its mark kept, a pin not checked, more rows than a
  tile holds, a missing checkout, a check past its limit (cut to five seconds
  for the test), one that failed, one that printed text and one that ignored
  `--min-age` each came out as §5's row says, and a release under three days
  stayed off. Against the real checkouts, while the VMs' scripts had no
  `--json` yet, the gateway's check ran and each VM read *no --json option*;
  once selfhost-media, selfhost-apps and selfhost-personal had committed
  theirs, the same run read the Pi's 19 pins, the apps VM's 8 and the
  personal VM's 12 as up to date, and two of the media VM's as not checked,
  their dates being on GHCR's blob host, which this host's proxy refuses.
  `--seed` wrote its placeholder once and left it the second time; Homepage
  served it, and the tiles read *Not checked yet*.
- **`make validate`** passed 105 checks, and failed in turn the Updates mount
  removed, made writable or another volume's, the seed commented out, a
  widget asking another file, a row given a `target` and a status on a
  summary tile.

Not run: the timer under systemd, which this host lacks, so the `Environment=`
lines `schedule.sh` writes for a checkout elsewhere were read against
systemd.syntax(7) alone; and the summary on the Pi, where the registries are
asked without this host's proxy.

## 7m. The complete stop and the reinstall — what was run, 2026-10-24

Asked for on 2026-10-24: a way to stop everything on the
gateway, and to reinstall all of it. `scripts/gateway-ctl.sh` holds the four
actions, behind `make stop`, `make start`, `make purge` and `make reinstall`
(§5, docs/01-install.md, Stopping everything and Reinstalling). Run on the
host of §7e, Docker 29.8.2 and Compose 5.6.0:

- **A harness of 185 checks**, with `sudo`, `systemctl`, `docker` and `ip`
  replaced by stubs that log each call and keep their state in files, the
  root-owned paths mapped into a fake root, and the script run as `nobody`
  from a checkout `nobody` owned, so each part needing root went through
  `sudo`. Proved: the handover before anything stops, and a refused one
  stopping nothing, unless `FORCE=1`; with failover off, no handover and
  keepalived untouched; the timers disabled before their services stop, the
  one enabled service disabled, an alert instance stopped; every profile
  named to Compose; a container outside Compose (`gw-adguardhome-sync`)
  stopped and removed by name; a left `wg0` removed; one that will not stop
  failing the run and named. The purge removing every `gw_` volume but
  `gw_traefik_acme` (and that too with `ACME=1`), every `gw_` network, the
  `gateway-*` unit files and their links, the logrotate file, three state
  directories and the rendered files, and keeping `.gitkeep`, `.env`, the
  nftables and keepalived drop-ins, the standby sync's, inventory's and
  geoblock's state, and a volume of another name. Refusals that change
  nothing: a WireGuard session, a held backup lock, an unfinished restore,
  `gw_authentik_db_prerestore`, a wrong confirmation, a failing validate,
  backup or drill, a missing `FROM=`, root on another user's checkout, and
  each misplaced option. The reinstall in its order, from nothing and with
  `RESTORE=1` (`host-prep.sh`, its empty `gw_authentik_db` dropped,
  `restore.sh --yes`, then `setup.sh --reload`); Postgres started alone when
  stopped; a failure after the stop keeping the record and printing the line
  to resume with, a second run refused, and resumed with `FROM=`, or with
  `NO_BACKUP=1` after a run that took none.
- **The purge against real Docker**, from a root-owned scratch checkout with
  the contract `.env` and `systemctl` stubbed: containers labelled as the
  project's service, as an orphan and as a one-off, one with no labels and
  one created but never started were removed; so were every `gw_` volume
  but `gw_traefik_acme`, every `gw_` network, and the anonymous volume of a
  removed container (one before, none after). A container, a volume and a
  network of other names stayed. Compose 5.6.0 did not count hand-labelled
  containers as the project's, so its `stop` passed them by and the sweep by
  name and label removed them; containers Compose made carry its full set.
- **ShellCheck** is clean on the script, and `make validate` passes with it
  named among the scripts `setup.sh` does not run.

Not run: on the Pi, so systemd, `sudo`, the bouncer, keepalived and a real
handover, and a reinstall through a real backup, drill, install and restore.
The first `make stop` and `make start` there, then `make reinstall
RESTORE=1`, are the proof of those.

## 7n. The IoT network and the VLANs checked, and work devices weighed — what was run, 2026-10-24

Asked for on 2026-10-24: verify the IoT router and VLAN setup,
and consider how work-issued devices should be handled. No ER7206 was at
hand, and this host's proxy refuses TP-Link's sites, so its FAQs and guides
were read through search results, a secondary source; what each step must
achieve is still proved only by docs/09-iot.md §10 and docs/05-router.md §4
step 8 on the router itself.

- **Confirmed**: the ER7206's ports, 1 SFP WAN, 1 RJ45 WAN, 2 changeable
  WAN/LAN and 2 LAN (retail specifications), so four LAN-capable ports;
  FAQ 3309's one-way block, V1 hardware on firmware 1.2, standalone only,
  Direction ALL; FAQ 3745's controller rule, Omada Controller 5.9,
  LAN→LAN, Deny, IoT to LAN, States Type Auto; FAQ 4279, a new LAN joining
  every LAN port in standalone mode and only the chosen ones under a
  controller; FAQ 3157, a network of purpose *VLAN* added to every gateway
  LAN port and one of purpose *Interface* to the ports chosen; FAQ 4073, the
  default LAN untagged on every gateway LAN port, for good; the user guides'
  **Network > VLAN > VLAN**. The DMZ's controller-mode claims in
  docs/05-router.md §4 and §8 stand on these.
- **Changed**: docs/09-iot.md §4.2 gives the managed switch its true reason
  under a controller, which can hold an *Interface* network to chosen ports
  but cannot take the default LAN off a gateway port; the router's own UI,
  which a community report on V1 firmware 1.2.3 says standalone access
  control does not cover, in §1's table, §4.1 and §13, and in
  docs/05-router.md §11; the DMZ and rule 3 in §1's diagram. In
  docs/06-segments.md, an edge label still read "oifname accepr-*", from the
  `br-*` wildcard the bridges' names replaced; it now names the
  `ct status dnat` accept, and Traefik's ports as the exception. In
  docs/02-networking.md the DMZ diagram's Traefik branch now carries HTTP/3's
  udp 443 as the chain does.
- **Read against the code**: `iot.nft` admits the segment's DNS DNAT'd on 53
  and drops the rest, jumped to ahead of the bridge accept, and the
  standby's `standby.nft` and `dns-clients.sh` grant DNS to `${LAN_SUBNET}`
  and `IOT_SUBNET` alone, as docs/09-iot.md §7 says.
- **Found and closed**: `make validate` checked none of the DMZ's own
  values. `DMZ_VLAN_ID` 1, the LAN's VLAN, passed, which puts the DMZ in the
  LAN's broadcast domain past every rule here; so did 0, 4095 and `020`, a
  `DMZ_SUBNET` of any size but the /24 `11-dmz.network` writes, a
  `DMZ_PI_IP` or DMZ host outside it or on its network or broadcast address,
  two of them alike, a `DMZ_IF` past the kernel's 15 characters, and
  `DMZ_IF` equal to `LAN_IF`. A check of its own now refuses each: 16
  crafted values, each failing alone; the contract `.env` passes, at 105 OK;
  and with `DMZ_VLAN_ID=1` it was the only check in the run to fail.
- **Not confirmed**: FAQ 4040, which the pages cite and no search finds;
  whether Omada's *Gateway Management Page* rule also catches DHCP renewals
  sent to the gateway, which docs/10-work-devices.md §4.2 has proved after
  adding it.
- **Work devices**: docs/10-work-devices.md, proposed and not built (§7
  item 42).

## 7o. The pages set to the house's cabling — what was found, 2026-10-24

The cabling, as described on 2026-10-24: the Pi and the Proxmox host
on two of the ER7206's ports, and on the other two the house's two wall
ports, whose cables run straight back to it. Each wall port feeds an
unmanaged switch, one of which feeds a third, and personal and work
computers share them. The work laptops dock on Ethernet and have Wi-Fi too.
No router or switch was at hand; what follows reads the pages against that
description.

- **The DMZ holds as cabled, in standalone mode only.** VLAN 20's members are
  the Pi's and Proxmox's ports, tagged, and both wall ports' are VLAN 1
  alone, which docs/05-router.md §4's table now names. An unmanaged switch
  forwards a tagged frame like any other, so a wall port carrying VLAN 20
  would put every device behind it one `ip link add` from the DMZ hosts,
  past the Pi; §4 step 8 gains that check, from a laptop behind each wall
  port while the Pi captures. Under an Omada controller a network of purpose
  *VLAN* is tagged on every gateway LAN port (FAQ 3157, §7n), the wall
  ports' included, so adoption now waits for a managed switch beside the
  router holding the Pi, Proxmox and both wall ports (§4 step 1, §8).
- **The pages assumed ports the house does not have.** docs/09-iot.md §3 put
  the household access point and the TV's wall port on router ports and the
  IoT access point on a managed switch beside the router, and its §6 offered
  "any free wall port"; docs/10-work-devices.md §6 gave the office a wall
  port of its own; docs/06-segments.md §3.1 called a managed switch
  something VLAN 20 requires; docs/05-router.md §10 and docs/07-standby.md
  step 2 gave the household access point and the standby router ports. Each
  now follows the cabling: the IoT access point and the work docks share a
  wall port through an 802.1Q switch put in place of that room's unmanaged
  one, the router port feeding it a trunk (VLAN 1 untagged with PVID 1,
  VLAN 30 and 40 tagged, never 20), one switch serving both; or, for work, a
  wall port given to it alone, in standalone mode only, since a controller
  keeps the default LAN on every gateway port (FAQ 4073).
- **Added to the work-device proposal**: a docked laptop is on every network
  its Wi-Fi remembers, so it forgets the household's before it moves
  (docs/10-work-devices.md §6 and §9); the switch's UI must not answer from a
  work port (§10); and Ethernet as a decision of its own, making nine (§11).
- **Not confirmed**: whether the ER7206 drops, on ingress, a frame tagged for
  a VLAN its port is not a member of. docs/05-router.md §4 step 8's capture
  on the Pi answers that either way; the ping alone would not, were only the
  replies dropped on the way out.

## 7p. The access points chosen — what was decided, 2026-10-26

The Omada EAP723 recommended on 2026-10-24 was bought. Decided on 2026-10-25:
against an Omada controller and for one 802.1Q switch for now, its model still
open, and on 2026-10-26 to run the IoT network on an old TP-Link dual-band
router in access-point mode. As to which networks each access point carries, the
EAP723 was chosen for the household's SSID and the work network's, and the old
router for the IoT network alone. The aim for later is switches that are
reliable, preferably open source, and from vendors without national-security
concerns.

- **docs/10-work-devices.md**: decisions 1 to 3 taken; §5 is now the
  EAP723's settings, standalone, its address on the LAN, Layer-3
  accessibility off, Guest Network off, and 802.3at power from the switch
  or an injector, since none comes in the box. An access point that holds
  no address in the segment needs no rule letting the administrator in, so
  the router's first rule, the permit to `192.168.40.2`, and its
  `WORK_AP` and `ADMIN` groups are gone: three rules standalone, four under
  a controller, renumbered throughout, the diagram and §10 included. §10
  runs once per SSID, and checks the EAP723's UI from the work SSID.
- **docs/09-iot.md**: the old router named as the access point, with a note
  that unmaintained firmware is acceptable in that segment alone; the
  EAP723's port, on the same switch, out of VLAN 30; the household
  passphrase rotated where the household's SSID moves to the EAP723.
- **docs/06-segments.md §3 and §3.7, docs/05-router.md §4 step 1 and §8**:
  the EAP723 replaces the downstream router once it covers the house, and
  every controller section is marked unused.
- **§5** gains the row on the controller and the access points' roles.
- **Not confirmed**: the EAP723's standalone menus, its PoE draw (18.6 W in
  a third-party table, 802.3at in TP-Link's datasheet), and whether its
  standalone firmware offers any limit on who reaches its UI beyond the
  subnet. The pages state what each setting must achieve; §10 proves it.

## 7q. Four pins moved — what was run, 2026-10-27

The request was for every service at its newest release on 2026-10-27. Four of
this repository's pins had one, each publishing linux/arm64: wg-easy 15.5.0,
adguardhome-sync v0.9.5, Dozzle v11.3.5 and Uptime Kuma 2.5.8; §5's rows say
what was read in each. All four were under four days old by their registries'
dates, so the Updates group would not have listed them yet; the request moved
them. Everything else here was current or deliberately held (`HELD` in
`check-tags.sh`). Two changes ride with the pins: Dozzle's clean-up schedule is
locked by `DOZZLE_AUTO_CLEANUP: "off"`, and adguardhome-sync, whose image is now
Alpine with Go's toolchain, runs read-only with no capability; `validate.sh`
requires both, refuses a `DOZZLE_AUTO_CLEANUP` that would stop Dozzle at start,
and refuses a `WG_INTERFACE` other than wg0. Runs were on a test host with
Docker 29.8.2 and Compose 5.6.0, removed afterwards; GHCR's and quay.io's blob
hosts refused it, so wg-easy and adguardhome-sync could not be pulled.

Run:

- **Dozzle v11.3.5**, Docker Hub's image, as this stack's hub (its
  environment, `DOZZLE_AUTO_CLEANUP: "off"` among it, read-only, `/tmp` and
  `/data` tmpfs, `dozzle.yml` read-only, its own socket proxy on
  `dozzle.cfg`) beside the media VM's agent as `stacks/logs.yaml` defines it,
  with its own proxy on `dozzle-agent.cfg`, and a pair made as
  `dozzle-pair.sh` makes it: both healthy and on the pair; `agent-test`
  connected. `/api/setup` reported `windowOpen`, `canWrite` and
  `canWriteUpdates` false and `autoPruneMode` locked; `PATCH /api/setup/config`
  for actions, the shell, the update schedule, `updateContainers` and the
  clean-up schedule, agent add and removal, the certificate, the restart,
  the account and the auth each answered 403. The agent's
  `/api/hosts/{host}/reclaimable` answered 404, and through both proxies
  `/system/df` answered 403 and `/containers/json` 200. Recreated without
  `dozzle.yml`, the window open: with the variable the clean-up schedule
  answered 409 and stayed off, and actions 409; without it the schedule
  answered 204 and became daily. `DOZZLE_AUTO_CLEANUP=hourly` exited 1,
  "invalid auto cleanup mode". With hub and agent on one daemon in the test,
  the hub logged that an agent with its own host ID was found and dropped
  the duplicate, which two hosts never share.
- **Uptime Kuma**, §7 item 26, from a scratch copy of the working tree with
  the contract `.env`, under Compose renamed as in §7j (`b7g_*`, `b7g-*`):
  2.5.7 converged from empty and checked clean; 2.5.8 over that volume
  answered in 2 seconds as uid 1000 on Node 22.23.4 and `--check` was clean;
  a monitor renamed with its interval changed, and another deleted, through
  the UI's own events, were named by `--check` (exit 1) and put back, after
  which `--check` and a second converge changed nothing;
  `--push gateway-backup` exited 0 and its newest beat read up, `OK`, a push
  for a job nothing declares exited 1, and `heartbeat.sh`'s read of the newest
  row worked. 49 objects, one status page, 56 migrations. From an empty volume
  2.5.8 converged and checked clean, the volume taken over by uid 1000.
- **adguardhome-sync v0.9.5** as a stand-in, as §5's row says: upstream's
  linux/amd64 release binary, whose SHA-256 matched `checksums.txt`, in the
  tag's final-stage layout on `golang:1.27-alpine` (uid 1001, `/bin/sh`, Go
  1.27.3), with the service's rendered environment and pin mount, read-only,
  no capability and `no-new-privileges`, between two AdGuard v0.107.79
  containers, the standby on HTTPS 3443 with a certificate for its address.
  The first push set the Pi's user rules, rewrite and DNS settings, and the
  log check passed; the two AdGuards then agreed on user rules, rewrites and
  upstreams, the standby keeping its two blocklists and TLS. A second push was
  clean. A certificate the standby does not serve logged
  `x509: certificate signed by unknown authority` at ERROR, exit 0 all the
  same, and the log check failed. Its first line reads `"version":"0.9.5"`,
  which `validate.sh`'s canned logs now carry, with v0.9.5's callers.
- **`validate.sh`** on fresh copies of all five repositories with the contract
  `.env` files and ShellCheck: exit 0, 105 OK, no FAIL and its nine notes, as
  before the moves but for the wg-easy tag in one line. Six breakages, each on
  its own copy, each failed alone and for its own reason: the sync service's
  `read_only`, its `cap_drop` and its `no-new-privileges` each removed;
  `WG_INTERFACE: wg1` given to wg-easy; `DOZZLE_AUTO_CLEANUP: "hourly"`, named
  as stopping Dozzle at start; and the variable removed, named among the
  settings the wizard could then write.
- **wg-easy 15.5.0**, its server built from the tag with its own lockfile (pnpm
  12.14.0; `pnpm build`, Nitro, 33 seconds), not the image: GHCR's blob host and
  Alpine's package mirror both refuse this test host. It ran on Docker Hub's
  `node:24-bookworm-slim` through `stacks/access.yaml` as written, with the
  contract `.env` but `LAN_IF=end0`, and an override that mounted the build and
  stubs for `wg` (X25519 keys made by Node's own crypto), `wg-quick`,
  `iptables`, `ip6tables` and `modinfo`, so no interface or rule was made. The
  first start ran the migrations, 0009 included, logged "Creating initial user"
  and closed setup, its hooks stored with `{{interface}}`. `wg-easy-config.sh`
  set the device from `eth0` to `end0` and the keepalive from 0 to 25 and
  restarted wg0; a second run read the database, needed no login and changed
  nothing; `--check` and `--check-password` failed only on admin's missing TOTP,
  as they must. The PostUp it wrote to `wg0.conf` masquerades 10.8.0.0/24 out of
  `end0` and accepts forwarding in and out of `wg0`, the template filled in.
  With `WG_HOST`, `WG_PORT` and `PI_LAN_IP` changed in `.env`, one run moved the
  listen port, the peers' endpoint and their DNS and named the router forward
  and public record to move; the next changed nothing. A peer made through the
  API got 10.8.0.2, and its configuration the new endpoint, DNS and keepalive
  25; its `GET /api/client/:id` carried 37 fields, the public key but neither
  the private key nor the preshared key. Restarted, it logged "Setup already
  done", and a converge changed nothing. The server logged no error.

Not run: wg-easy 15.5.0's and adguardhome-sync v0.9.5's own images, which only
GHCR and quay.io serve, and wg-easy's WireGuard and iptables, stubbed above;
Kuma's monitors against real targets; Dozzle on the Pi's Docker.

## 7r. qui on the media VM — what was run, 2026-10-27

The request was for qui, autobrr's web interface for qBittorrent, on 2026-10-27.
selfhost-media runs it under the `qui` profile, its account made before it
serves anyone and its External Programs shut (its AGENTS.md, sections 5 and 8);
here it gains what every admin route has:

- **The route** `qui.${DOMAIN}` on `chain-admin`, to `${VM_MEDIA_HOST}:7476`
  with the Host passed through, which qui's allowlist names.
- **Its application in Authentik**, `qui`, a forward-auth provider in the
  embedded outpost, bound to `gateway-admins` alone, in `access.yaml`.
- **Its monitor**, `${VM_MEDIA_HOST}:7476/health` under the `qui` profile, which
  `.env.example`'s `MEDIA_PROFILES` now lists. selfhost-media declares the
  image's own healthcheck, so `make validate` compares the two paths.
- **docs/04-services.md**: qui on `media_ingress` in the diagram.

`make validate` against its siblings with the contract's `.env` files: 105 OK
and no FAIL, the media VM's 16 routed ports its 16 published, and the 12
monitors whose services' healthchecks name a URL asking what those ask, qui's
among them. Each failed alone: the monitor asking `/healthz`, the service sent
to 7477, `qui` missing from `MEDIA_PROFILES`, and the application's binding to
`gateway-admins` removed, "anyone who can sign in reaches it".

On 2026-10-30, the route ran: Traefik v3.7.16 with this
repository's own rendering of qui's router, service, `chain-admin` and TLS
options, a test CA's certificate in place of Let's Encrypt, and a stand-in
answering as Authentik's outpost, in front of qui on its published port. Without
a session it sent the browser to sign in; from outside `ADMIN_SUBNET`, 403; with
one, qui's page with the security headers, its assets gzipped, its own sign-in
with a `Secure` cookie, and its event stream unbuffered (selfhost-media's
AGENTS.md, section 8). Not run: the real outpost and Let's Encrypt.

## 7s. openGym on the personal VM — what was run, 2026-10-27

The request was for openGym, a workout and body-weight tracker, on 2026-10-27.
selfhost-personal runs it under the `gym` profile, its nginx on
`personal_ingress` and its server on an internal network of its own, signing
each partner in by passkey, its sign-up closed once both profiles exist (its
AGENTS.md, sections 5 and 7, item 39); here it gains what every personal route
has:

- **The route** `gym.${DOMAIN}` on `chain-personal`, the name openGym's passkeys
  are bound to (its `RP_ID`), to `${VM_PERSONAL_HOST}:8383`, with Traefik's
  health check on `/api/health`.
- **Its application in Authentik**, `gym`, a forward-auth provider in the
  embedded outpost, bound to `personal` alone: openGym has no OpenID sign-in.
- **Its monitor**, `${VM_PERSONAL_HOST}:8383/api/health` under the `gym`
  profile, which `.env.example`'s `PERSONAL_PROFILES` now lists.
- **docs/04-services.md**: its row, its health path, and openGym's sign-up among
  what forward auth guards.

`make validate` against its siblings with the contract's `.env` files: 105 OK
and no FAIL, the personal VM's 6 routed ports its 6 published, and its 6
monitors and Traefik's checks asking what each service's healthcheck asks,
openGym's among them. Each failed alone: the application's binding to `personal`
removed, "admits anyone who can sign in"; Traefik's check on `/`; and the
published port moved to 8384.

Not run: openGym itself, whose images the proxy here refuses, and so the route
to it.

## 7t. Three pins moved — what was run, 2026-10-30

The request was for every service at its newest release on 2026-10-30. Three of
this repository's pins had one, each publishing linux/arm64: Dozzle v11.4.0 and
Vector 0.61.0, both of 2026-10-29, and CrowdSec v1.8.2 of 2026-10-26; §5's rows
say what was read in Dozzle and CrowdSec. All three were under four days old by
their registries' dates, so the Updates group would not have listed them yet;
the request moved them. Everything else here was current or held (`HELD`
in `check-tags.sh`), and the host bouncer's newest release is v0.0.38, which
`smoke.sh` already lists as audited. Runs were on a test host with Docker 29.8.2
and Compose 5.6.0, removed afterwards.

Vector 0.61.0, read from its tag: its one breaking change makes a `vector`
sink's address without a scheme mean HTTPS, and this stack has no `vector` sink.
The `file` and `docker_logs` sources, `dedupe`, `remap` and the `file` sink are
byte-identical to 0.60.0's, and with them every line cited here and in the
template; `timezone_to_offset` is unchanged. The rest is other components',
VRL's new `range` and the bundled root store, which drops the roots Mozilla has
since distrusted, `emSign ECC Root CA - G3` among them: a log host behind
`LOG_REMOTE_URL` whose chain ends at one now fails validation.

Run:

- **Dozzle v11.4.0**, Docker Hub's image (its label names the release commit),
  as this stack's hub beside the media VM's agent, each behind its own proxy,
  exactly as §7q ran v11.3.5: both healthy, and `agent-test` connected on the
  pair. `/api/setup` reported `windowOpen`, `canWrite` and `canWriteUpdates`
  false; the config route for actions, the shell, the update schedule,
  `updateContainers` and the clean-up schedule, agent add and removal, the
  certificate, the restart, the account and the auth each answered 403. The new
  update route, a restart, the reclaimable route and `/api/update/self/check`
  each answered 404, and the page carried `"enableUpdates":false`. Through both
  proxies `/system/df` answered 403 and `/containers/json` 200. Recreated
  without `dozzle.yml`, the window open: with `DOZZLE_AUTO_CLEANUP` the clean-up
  schedule answered 409 and stayed off, and actions 409; without it the schedule
  answered 204 and became daily. `DOZZLE_AUTO_CLEANUP=hourly` exited 1, "invalid
  auto cleanup mode".
- **Vector 0.61.0** on this tree's own rendering of `vector.yaml` and, with a
  test `LOG_REMOTE_URL`, `remote.yaml`, the shared socket proxy's policy in
  front of Docker: `vector validate` passed at 0.60.0 and 0.61.0. 0.60.0,
  0.61.0, 0.60.0 and 0.61.0 in turn took over the access log's checkpoint, each
  healthy, while the log grew during each run and between them, and its 320
  lines were archived once each, none missing. A container that wrote three
  lines a second apart and exited ten seconds later had its last line archived
  once; the same text written twice, twice; 300 lines at once, 300. Over nine
  sample access-log lines, the copy a stand-in log host received carried none of
  eight credentials, each `REDACTED` (`api_key`, `id_token_hint` behind
  `\u0026`, Ghostfolio's `/auth/eyJ…`, `token`, `code`, `state`,
  `token_type_hint`, `itoken`), and `q=tokenomics`, `/api/v1/auth/anonymous` and
  `/en/authors/eyJunk` whole; the local archive kept all eight, as §5 says it
  does. The host saw the `Authorization` header from `LOG_REMOTE_TOKEN`. Neither
  release logged anything at `warn`.
- **`validate.sh`** on fresh copies of all five repositories with the contract
  `.env` files and ShellCheck: exit 0, 106 OK, no FAIL and eight notes, as
  before the moves but that, with Docker running, the socket proxy's template
  was compared with its image, OK, rather than noted.

Not run: CrowdSec v1.8.2. Its entrypoint asks `version.crowdsec.net` for the hub
branch, and the collections fetch `hub-cdn.crowdsec.net` and
`hub-data.crowdsec.net`; the test host's proxy refuses all three, so neither
v1.8.1 nor v1.8.2 could install this stack's collections, and each exited at
start. Nor were Dozzle and Vector run on the Pi's Docker.

## 7u. Three pins moved — what was run, 2026-11-03

On 2026-11-03, the request was again for every service at its newest release.
Three of this repository's pins had one, each publishing linux/arm64: Traefik
v3.7.17, tagged on 2026-10-29 and pushed to Docker Hub on 2026-11-03; Uptime
Kuma 2.5.9 of 2026-10-31; and adguardhome-sync v0.9.6 of 2026-11-01. §5's rows
say what was read in each. Everything else here was current or held (`HELD` in
`check-tags.sh`), the plugin at v1.8.1 and the host bouncer at v0.0.38 among
them, and so were the standby's Unbound and AdGuard. Runs were on a test host
with Docker 29.8.2, removed afterwards.

Run:

- **Traefik v3.7.16, then v3.7.17**, on this tree's rendered static and dynamic
  configuration, changed as §7j's run changed it — the plugin as a local
  plugin, ACME pointed at nothing, `api.insecure` to count what it built — and
  with the Docker provider dropped, there being no socket proxy, so only the
  file provider's routers were built, with two of the test's own in front of an
  echo backend, one on `chain-admin` and one on `crowdsec`. A stand-in answered
  as Authentik's outpost, and CrowdSec v1.8.2 as a LAPI alone. Each tag built
  42 routers, 39 services and 18 middlewares, every one enabled, and logged the
  same error and warning lines, the plugin loaded. From `ADMIN_SUBNET`,
  `chain-admin` sent a request without a session to sign in and passed one with
  it; from outside, 403. With a session, a client's `X_authentik_username` and
  `X.authentik.username` never reached the backend, only the outpost's
  `X-Authentik-Username`. A CONNECT over HTTP/1.1 and HTTP/2 answered 501. An
  event stream through `chain-admin`, gzip asked, came back gzipped with its
  first event in 12 to 18 ms over both. A ban on the edge bridge's address
  answered 403 within one poll, a LAN address beside it 200, and the deletion
  200 again; the LAPI listed the bouncer as v1.8.1. A search on SearXNG's
  router, with a session and without, wrote no access-log line and its query
  nowhere, where `homarr-refused`'s 418, `web-to-websecure`'s 301 and the test
  router's 200 each wrote one, and the ping none. Each was healthy within two
  seconds of a restart. One answer differed: on the ping entry point v3.7.16
  answered 200 to a request with 9,438 header lines, where v3.7.17 answered
  500 and refused 501 with 431, before routing and unlogged.
- **Uptime Kuma 2.5.9** over 2.5.8's volume, with this stack's flags, as §7q
  ran 2.5.8: `uptime-kuma.sh` filled 2.5.8 from empty and checked clean; 2.5.9
  over it checked clean; a monitor renamed with a new interval and another
  deleted, through the UI's own socket events, made `--check` fail naming both,
  and a converge put both back; a second converge changed nothing; a push for
  `gateway-backup` stored `OK`, and one for a job nothing declares exited 1;
  `heartbeat.sh`'s read of the newest row worked; 56 migrations, 50 monitors in
  7 groups and one status page. Kuma logged one `FOREIGN KEY` failure, the
  daily statistics of the monitor deleted while its check was in flight. From
  empty, 2.5.9 converged and checked clean, the volume taken over by uid 1000.
- **adguardhome-sync v0.9.6** as a stand-in, GHCR serving no layers here:
  upstream's linux/amd64 release binary, checked against `checksums.txt`, in
  v0.9.6's own final-stage layout — `scratch`, the CA bundle, zoneinfo and the
  binary as 1001, four layers as GHCR's manifest lists — between two AdGuard
  v0.107.79 containers, read-only and with no capability, with the service's
  rendered environment and mount. It has no shell. Two pushes were clean by
  `standby-sync.sh --check-log`; the standby's user rules, rewrites and
  upstreams equalled the Pi's, its two blocklists and TLS left alone; the six
  disabled features were named; and a certificate the standby does not serve
  made the push log `x509: certificate signed by unknown authority` and the
  log check fail. Its log lines carried v0.9.5's callers, and
  `"version":"0.9.6"`.
- **The architecture**, read against the code, as on 2026-10-24: the README's
  and §2's account of the VMs, docs/04-services.md's diagram of the media VM
  and its tables of the apps and personal VMs' routes held, each route's host,
  chain and port as the rendered routers have them, and each service named on
  the network its VM's Compose puts it on. qui and openGym, new since, each
  have a route, a monitor and an Authentik application; the dashboard keeps
  one tile per VM, as designed. The standby's README diagram and §2 held
  against its `compose.yaml`. Nothing here changed; two VM repositories'
  pages did (their AGENTS.md, section 8).
- **`validate.sh`** on fresh copies of all five repositories with the contract
  `.env` files and ShellCheck: exit 0, 105 OK, no FAIL and nine notes, the
  same as before the moves; Docker was not running there, so the socket
  proxy's template was noted rather than compared with its image, as §7t's
  run compared it.

Not run: the three on the Pi's Docker; Traefik's Docker provider and its label
routers, Authentik's own outpost and Let's Encrypt; and adguardhome-sync's
published image, which GHCR alone serves and would not let the test host pull.

## 7v. jsDelivr off the gateway's pages — what was run, 2026-11-03

On 2026-11-03, the request was that nothing here use jsDelivr, then that what
remained of it go. The test: no page, script or server of the house asks
`cdn.jsdelivr.net` for anything; an address in a file nothing runs — a README,
a default the application overrides, a route nothing serves — is not a use.
Every image the gateway runs was searched file by file for the name. Traefik,
AdGuard and Dozzle hold none. wg-easy 15.5.0, built from its tag, holds none in
`.output`. Authentik's are Django's GIS widgets and drf-spectacular's defaults,
neither routed (only `SpectacularAPIView` and `APIBrowserView` are). Three
uses were live, and each is now refused at Traefik:

- **qui's and Dispatcharr's API pages**, Swagger UI and ReDoc, whose code comes
  from jsDelivr: `qui-refused` and `dispatcharr-refused` on `noop@internal`,
  the schemas left answering (§5). On Traefik v3.7.17 with the template's
  rules and an echo backend: the seven refused paths 418, in any case and with
  a trailing slash or a doubled one, and ten of the apps' own paths 200.
- **Uptime Kuma's flag font**: `chain-status`, with `fonts-self` (§4). In
  Chromium with Windows's emoji drawing simulated, Kuma's own polyfill asked
  jsDelivr for the font on Kuma's port and was refused it, with nothing sent,
  through Traefik.
- **Homepage's icons**, none of which is set: `validate.sh` now fails an
  `icon` key in its configuration, since every icon name becomes a jsDelivr
  address (§5).

`validate.sh` was run on nine broken copies: either refusal dropped, narrowed
to Swagger, widened to all of `/api/`, made case-sensitive or pointed at the
app; a tile with an icon; Kuma back on `chain-admin`; the policy admitting
jsDelivr; and `chain-status` without forward auth. Each failed, naming what
broke.

Asked then to resolve what remained, Kuma's flags among it, the same day:
Kuma is built here (`images/uptime-kuma`, §5), its flag font its own, and
the policy kept as the guard. Built through `stacks/observability.yaml`
from a copy of this tree with the contract's environment in 32 s, a cached
rebuild in 1; upstream's owners and modes kept; no script of its page,
plain, gzipped or brotli'd, named jsDelivr, and each compressed copy
decompressed to the changed script. Behind Traefik v3.7.17 with
`fonts-self` the font answered 200 as `font/woff2`, the script with brotli
asked named no jsDelivr, and in Chromium with Windows's emoji drawing
simulated the polyfill ran, its font loaded from
`/assets/TwemojiCountryFlags.woff2`, no other host was asked and the policy
refused nothing. `validate.sh` on six more broken copies — the tag apart
from the Dockerfile, pullable, built from elsewhere, an `ADD`, another
service built here, and a `gw-` image nothing builds — failed each.

## 7w. Two pins moved, the standby's with them, and the architecture reviewed — what was run, 2026-11-06

On 2026-11-06, the request was for everything at its newest release, and for
the architecture to be audited and its improvements and ideal recorded. Two
of this repository's pins had a release, each publishing linux/arm64:
AdGuard Home v0.107.80 of 2026-11-03 and Dozzle v11.4.1 of 2026-11-05. The
standby's AdGuard moved with this one's, its Unbound staying at 1.26.2,
still `klutchell/unbound`'s newest version tag (its newer tags name builds,
not releases). Everything else was current or held. The review is
docs/11-architecture-review.md, and its open findings §7's item 43.

Read:

- **AdGuard Home v0.107.80**, five commits from v0.107.79: Go 1.27.3 for its
  security fixes, Multipath TCP turned off for CVE-2026-98432, newer
  `x/crypto` and `x/net`, a query-log decoding fix, a Windows fix and the
  release scripts. No handler, `openapi.yaml` or file cited here or in the
  standby changed, so every citation moved.
- **Dozzle v11.4.1**, §5's row: three new reads in the agent, two new hub
  routes that both proxies refuse, and a clean-up label.

Run, on a test host with Docker 29.8.2, removed afterwards:

- **AdGuard Home v0.107.79, then v0.107.80 over its configuration and work
  directory**, the work directory 0700 and bind-mounted as the standby's
  `compose.yaml` mounts it: v0.107.79 set up from empty through the calls
  `adguard-setup.sh` makes — the unauthenticated wizard, a rewrite, the
  query-log and statistics settings, and the TLS pair for 3443 made for one
  address — then both answered alike: status, `filtering/status` in the
  shape `adguard-filters.sh` reads, the rewrite over DNS, HTTPS on 3443 with
  the made certificate pinned and refused with the public roots, and a
  login answered 200, 403 five times and then 429, for `block_auth_min`.
  Neither warned of its work directory's mode; after setup v0.107.80's
  wizard answered 404, a second install 404. The setup script itself was not
  run: it reaches the blocklists through AdGuard's own upstream, Unbound,
  which the test host had not.
- **Dozzle v11.4.1**, as the hub beside the media VM's agent, each behind
  its own proxy, as §7t ran v11.4.0, with the same results (§5's row); the
  new network and volume routes passed on each proxy's 403.
- **`validate.sh`** on fresh copies of all five repositories with the
  contract `.env` files and ShellCheck: exit 0 in each, this one 107 OK, no
  FAIL and eight notes, Docker running, so the socket proxy's template was
  compared with its image; media 17 OK, apps 16, personal 16 and the
  standby 17. The VMs' new rules each failed a broken copy (their AGENTS.md,
  section 8).

Not run: either release on the Pi's or the Zero's own Docker, and
`adguard-setup.sh` and `adguard-filters.sh` end to end.


## 7x. The Proxmox pages checked against Proxmox VE 9.2 — what was run, 2026-11-07

On 2026-11-07, the request was for the outstanding issues to be found and
resolved, and the Proxmox VMs' setup verified. Proxmox's own hosts answered
this time (`pve.proxmox.com`, `git.proxmox.com`), so docs/08-proxmox.md was
read against the release and the code it relies on: Proxmox VE 9.2 of
2026-05-21, its manuals at 9.2.13, and qemu-server at its commit of
2026-11-05.

Read:

- **A dump's restore** (`restore_update_config_line` in qemu-server's
  `src/PVE/QemuServer.pm`): a drive marked `backup=0` comes back as a
  commented line, so the media VM's scratch copy never attaches the library
  HDD, and a VM restored for real needs the disk passed again. Its `onboot`
  and `hostpci` lines come back as they were, its MACs new only with
  `--unique`. `restore_vma_archive` writes the dump's `qemu-server.fw` back
  as `/etc/pve/firewall/<vmid>.fw`, and the API's destroy removes it
  (`remove_vmfw_conf`), purge or not.
- **`qmrestore`** hands its archive to the VM create call, which takes a
  storage volume ID as well as a path, so `vmbackup:backup/<file>` serves a
  directory storage and a NAS share alike, where `/mnt/vmbackup/dump/` named
  only the first: Proxmox mounts a NAS share at `/mnt/pve/<id>`.
- **The dump** (`src/PVE/VZDump/QemuServer.pm`): snapshot mode treats a VM
  with a PCI device like any other, and logs each disk it leaves out as
  `exclude disk '<name>'`.
- **The manuals** of `qm`, `qmrestore` and `pvesm`: every option §12 and the
  VMs' pages use exists as they use it — `--balloon`, `--hostpci[n]`'s
  `pcie`, `--net[n]`'s `link_down`, `--onboot`, `--scsi[n]`'s `backup`,
  `qm set --delete`, `qmrestore --storage` and `--unique`,
  `qm destroy --purge` and `pvesm list --content`.
- **9.2's release notes**: its nftables firewall is still opt-in, so §8's
  firewall builds the `fwpr<vmid>p0` ports the VMs' pages check, and nothing
  else in them changes a step here.
- **Debian's current netinst** is 13.7.0, with `SHA256SUMS` and
  `SHA256SUMS.sign` beside it, which §10 now names.

Changed: §10 says where the VMs' installer and its checksum come from. §12
keeps the personal VM's dump to the host's own USB disk, since a dump is
unencrypted and that VM's data leaves it encrypted or not at all; restores by
volume ID; turns the copy's **Start at boot** off; says the media VM's copy
stops in emergency mode for want of its library, which still proves its
system disk; and gains the restore after a lost SSD. docs/01-install.md
names `ADMIN_SSH_KEYS` among the values to fill in.

Not run: any of it on a Proxmox host.

## 7y. Every host's own packages pinned, required and installed by setup — what was run, 2026-11-07

On 2026-11-07, the request was for the dependencies that run on each machine,
the Pi's first, to be pinned to their latest versions, required, and
installed and updated by the hosts themselves. Until then Docker's engine was
whatever its guide installed the day each host was built, the bouncer
whatever packagecloud served, Debian's packages a line of `apt install` per
page, and nothing moved any of them again but a person.

Built: `tools/host-packages.txt`, the list, and `tools/host-packages.sh`,
which every `setup.sh` runs as its first step, `packages`, and every
`make reload` again (the standby's `make setup`); each `smoke.sh` reads its
`--check`, and `bouncer-setup.sh` its `--pin`. The keys are committed in
`tools/apt-keys/`; `tools/estate.py packages` holds their fingerprints, the
list's shape, Docker's engine packages at one version, and CI's Compose at
the hosts' pin, which `sync-compose` moves after Renovate does. Renovate reads
both vendors' arm64 indexes through its deb datasource.

Read:

- **Docker's index for trixie**, arm64 and amd64 alike on 2026-11-07:
  docker-ce, its CLI and rootless extras at 5:29.9.3-1~debian.13~trixie,
  containerd.io 2.4.2-3, buildx 0.38.1-1 and Compose 5.7.0-1, each the
  newest. docker-ce depends on `iptables` and `nftables`, recommends
  `docker-ce-rootless-extras`, which the list therefore pins with the
  engine, and conflicts with `docker.io`. Compose 5.7.0's own
  `docker-compose-linux-x86_64.sha256`, which CI now checks, is
  `7758048a…cc12a2`.
- **packagecloud's `any` index**, arm64 and amd64: the bouncer at 0.0.38, the
  newest, and 0.0.36 before it. Its maintainer scripts at 0.0.38
  (`postinst`, `prerm`, `_bouncer.sh`): `prerm` stops the bouncer on every
  upgrade, and `postinst` starts it on any configuration whose key is not
  the placeholder, so a move on a key the LAPI no longer takes fails in
  `postinst`; `set_local_port` returns at once without a local `cscli`, so it
  never touches the rendered file here.
- **Both keys**, by `gpg --show-keys`: Docker's primary is
  `9DC858229FC7DD38854AE2D88D81803C0EBFCD88`, the fingerprint
  docs.docker.com publishes, and packagecloud's for CrowdSec
  `6A89E3C2303A901A889971D3376ED5326E93CD0C`; neither key nor subkey expires.
- **Debian 13.7's archive**, through `apt-cache policy` for both
  architectures: every floor in the list is trixie's release that day, and a
  rebuild's `+bN` differs between them (logrotate 3.22.0-1 on amd64,
  3.22.0-1+b2 on arm64), so the floors leave it out.
- **Renovate's deb datasource** at 44.206.2: it reads `Packages.gz`, which
  both repositories serve with a signed `InRelease`, and dates no release,
  so `minimumReleaseAge` needs `minimumReleaseAgeBehaviour:
  "timestamp-optional"` or nothing is ever proposed.
- **Docker's live-restore**: supported through a patch release, not across a
  minor one, where the daemon may not reconnect to its containers.

Run, in Debian 13.7 under systemd, as the media VM and the gateway, amd64:

- A fresh host: the key and the source written, the six Docker packages at
  their pins and held, thirteen Debian packages to their floors, the engine
  started where the package's own start was blocked; a second run in 0.9 s,
  with no `apt-get update`. `--check` before: one FAIL per missing package
  and the missing key; after: seven OK.
- The engine at 29.8.2 and containerd at 2.3.6, with two containers running,
  one in the other's network namespace: the move across the minor release
  stopped both, installed, and started both again, the member on the second
  pass, still in its parent's namespace. From 29.9.2 to 29.9.3, within the
  minor release, both ran on, their start times unchanged.
- Refused, nothing installed: the list pinning 29.9.2 while 29.9.3 was
  installed; a source file naming Docker's repository and another; a Docker
  line in `sources.list`; a floor no source meets; and each of six malformed
  lines, with its line number. A hold lifted by hand failed `--check` and
  came back at the next run.
- An earlier `docker.list`, as the standby's old instructions wrote it, an
  upstream installer's trixie source for CrowdSec and the bouncer step's
  hand-made `.list`: each moved to `/var/backups/selfhost-apt`, after which
  `apt-get update` printed no warning, CrowdSec's `InRelease` verifying
  against the committed key. A key replaced by another was put back.
- The gateway with no `.env` left keepalived and arping out, and with
  `DNS_VIP` set asked for both.
- The bouncer step's install, extracted from `bouncer-setup.sh`, against a
  stand-in LAPI on 127.0.0.1:808 that took only the current key: a fresh
  install kept the rendered file through dpkg's conffile question and
  started on it once; a move from 0.0.36 on a key changed in between
  succeeded, the file written first; a package its `postinst` had left
  half configured was finished by `dpkg --configure`, where apt's reinstall
  failed with `Internal Error, No file name`. Each ended at 0.0.38, held.
  The order before this change, the package first, failed that move.
- A host on Debian's `docker.io` 26.1.5, a container and its volume on it:
  refused without a terminal; at one, answered `y`, Debian's five packages
  were removed and Docker's installed at their pins, and the container came
  back on 29.9.3 with its volume. The first attempt, which did not remove
  Debian's first, failed half way: `docker-buildx-plugin` overwrites Debian's
  `docker-buildx` without declaring it. A host left so was recovered by the
  step as it now is.
- Renovate 44.206.2 in local mode on the list: all seven pins extracted from
  both indexes, none with an update; with two set back, Compose's moved on
  the grouped branch and the bouncer's on its own, neither held for age.
- `tools/estate.py check`, ShellCheck over every script, and
  `tests/validate.sh --strict` for all six runs, under Compose 5.7.0.

Changed with it: every install page names no package to install by hand but
`git`, `make`, `sudo` and the guest agent to clone with; the bouncer's
decision and security pages, its gap and two failure modes; the standby's
Docker decision row; the estate briefing's layout and a decision row.

Not run: any of it on a Raspberry Pi, arm64 or Raspberry Pi OS, or with the
real LAPI. NVIDIA's packages on the media VM stay out of the list: they need
the card, Secure Boot's enrolment and a reboot, which its docs/01-proxmox.md,
section 3, leaves to a person.

## 7z. Every pin at its newest release — what was run, 2026-11-13

On 2026-11-13, the request was for everything to be updated to its latest
version, and every pin in the estate was surveyed against its newest release.
This repository's moved: Traefik to v3.7.18 of 2026-11-09, Dozzle to v11.4.2
of 2026-11-08, Homepage to v2.8.0 of 2026-11-11 and Uptime Kuma to 2.5.11 of
2026-11-12, each publishing linux/arm64, and three tags to their newest
builds: `postgres:18-alpine`, now PostgreSQL 18.7 of 2026-11-12,
`alpine:3.24`, built 2026-11-05, and `ubuntu/squid:7.2-26.04_edge`, built
2026-11-13. The standby's AdGuard Home and Unbound are still current. For
every host `../tools/host-packages.txt` moved containerd.io to 2.4.2-4, 2.4.2
rebuilt on Go 1.27.4 on 2026-11-12, and Buildx and Compose to 0.39.0 and
5.7.1 of 2026-11-11, CI's Compose with them; CI's `actions/checkout` moved
from the floating `v5` to v7.0.1, pinned by its commit; every workflow's
runner from Ubuntu 24.04 to 26.04, generally available since 2026-09-17; and
Renovate to 44.237.3, built on 2026-11-13. Eight of these are younger than
the three days Renovate waits — Homepage, Kuma, PostgreSQL 18.7, Squid's
build, containerd.io, Buildx, Compose and Renovate itself — and moved now
because every pin was asked for now. The VMs' moves are in their own
records.

Read:

- **Traefik v3.7.18**, §5's row: a `Host` argument is now held to a name or
  an address, path parameters on dot-segments are cleaned before routing, and
  `compress` reads an upper-case weight and bounds zstd's window; the rest
  needs what this stack does not run. Every citation was re-read and moved,
  `matcher.go`'s two lines down, and `validate.sh` reads the outpost's `Host`
  arguments by the matcher's new pattern.
- **Dozzle v11.4.2**, §5's row: one new setting, which Dozzle ignores here,
  and a Docker config's registry login for pulls and the image check, both
  off; no new Docker call.
- **Homepage v2.8.0**, §5's row: widget fixes and options; its `Host` check,
  icon resolution and health check are v2.7.0's.
- **Uptime Kuma 2.5.10 and 2.5.11**, §5's row: dependency updates and the
  embedded MariaDB's, which SQLite never reaches; no migration.
- **PostgreSQL 18.7**: 53 CVEs fixed, use-after-frees, buffer overruns in
  text search and privilege checks among them, and index fixes whose notes
  ask for a `REINDEX` of btree indexes on unbounded `bpchar` columns, of
  `gist_trgm_ops` indexes, and of any GIN index a multi-pass `VACUUM` may
  have left pointing at the wrong rows. The image's entrypoint is 18.6's byte
  for byte, so what `restore.sh`'s notes record of 18.6 holds.
- **Docker's packages**: containerd.io 2.4.2-4 is 2.4.2 rebuilt on Go 1.27.4
  (its packaging changelog); Compose 5.7.1 checks the OCI manifests it
  fetches against their digests, keeps a cache entry whole when replacing it
  fails and checks a Git commit out aside, on Go 1.27.4; Buildx 0.39.0 fixes
  Bake's filesystem entitlement checks and carries BuildKit 0.34.2.
- **`actions/checkout` v7.0.1**: v6 keeps the token it persists in a file of
  its own rather than `.git/config`, and v7 refuses a fork's pull request
  under `pull_request_target` and `workflow_run`; no workflow here reads the
  token from `.git/config` or runs on either event.
- **Renovate 44.237.3**: `--strict` validation asked for one migration,
  `dependencyDashboardTitle` to `dependencyDashboard.title`, now made.
- **Ubuntu 26.04's runner image**: nftables 1.1.6, keepalived 2.3.4, Python
  3.14 and PyYAML 6.0.3, nearer the hosts' Debian 13 than 24.04's.

Run, on a test host with Docker 29.9.2, removed afterwards:

- **Traefik v3.7.17, then v3.7.18**, on this tree's configuration rendered
  from `tests/fixtures/gateway.env`, on the host's network so that the plugin
  came from `plugins.traefik.io`, with stand-ins for CrowdSec's LAPI, a ban
  on 127.0.0.2 in its stream, for its AppSec component, refusing one path,
  and for a backend. Test-only: the API on loopback, an entry point with
  three routers to the backend, through `compress`, through `crowdsec` and
  through nothing, and ACME pointed at a closed port. Each tag: 45 routers,
  39 services and 20 middlewares, every one enabled with no error; the plugin
  loaded; the same error and warning lines, the Docker provider's and ACME's
  for want of either. Gzip, Brotli and zstd each answered, a zstd body
  decoded, and weights of 0 in either case gave none; 127.0.0.1 passed the
  bouncer, 127.0.0.2 got 403, and AppSec's refusal 403. A search on
  `searxng`'s router, refused by `lan-only`, wrote no line, while the
  redirect and the test routers wrote theirs, and no ping wrote one. One
  answer differed: `/x/..;/big.txt` and `/;/big.txt` reached the backend as
  sent on v3.7.17, 404, and as `/big.txt` on v3.7.18, 200.
- **Dozzle v11.4.1, then v11.4.2**, as the hub beside the media VM's agent,
  each behind its own proxy with this tree's allowlist, logging at info for
  the run, the agent given a host id of its own, since both shared the test
  host's daemon: both healthy, both hosts listed with their containers, a
  ticking container's log read through each, its inspection 200, and from
  each proxy the same calls with the same answers, `/networks` and
  `/system/df` refused 403 among them.
- **Homepage v2.8.0** with the stack's flags on its rendered configuration:
  healthy; "Gateway" on the first request after a start, a restart and a
  kill; no warning logged; a foreign `Host` 400 on the page and the API.
- **Uptime Kuma**, from scratch copies of HEAD's tree and this one with the
  contract `.env`, the service alone under Compose: 2.5.9 as built at HEAD
  converged from empty and checked clean; 2.5.11 over its volume converged
  with nothing to change and checked clean, after a `--check` sent before it
  had started exited 2, as the script says it does; a push for
  `gateway-backup` exited 0 and one for a job nothing declares 1; Node
  22.23.5, uid 1000, nothing logged as an error. From empty, 2.5.11 converged
  and checked clean, the volume taken over by uid 1000.
- **Authentik 2026.8.5 on PostgreSQL 18.7**, from empty with the stack's
  variables: ready in 91 s after 777 migrations, and among 827 indexes none
  of the kinds 18.7 asks to be rebuilt — no btree on an unbounded `bpchar`
  column, no GIN and no `gist_trgm_ops` index.
- **`alpine:3.24`'s new build** ran `scripts/render.sh` as `config-render`
  does: 26 files, those of a render on the host but for comments.
- **`ubuntu/squid:7.2-26.04_edge`'s new build**, Squid 7.7 as before, parsed
  the rendered configuration with the old build's 11 warnings and no other.
- **`tools/host-packages.sh`** for the media VM, in Debian 13: from empty,
  the six pins installed and held and the floors met; from HEAD's pins,
  containerd.io, Buildx and Compose moved in one run and held, a second run
  moved nothing, and `--check` gave seven OK lines.
- **Renovate 44.237.3** on a copy of this tree: `--strict` validation passed
  after the migration; a local extract resolved the dashboard enabled under
  its title, and found 56 images in 25 Compose files, ten Dockerfiles, seven
  Actions references, the household job's two npm entries, and eleven by this
  repository's own managers: the plugin, Renovate's image, the seven host
  packages and ShellCheck twice.
- **CI on Ubuntu 26.04**, in an `ubuntu:26.04` container with the tools its
  workflow installs: ShellCheck over every script, clean;
  `tools/estate.py check`, every check OK; and `tests/validate.sh --strict
  --pull` for all six runs under Compose 5.7.1, each exit 0 with no FAIL,
  this one 110 OK and with failover 113.

Changed with it: §5's rows for each, the gaps that name the versions their
audits reached, and the citations of every file that moved.

Not run: any release on the Pi's or the Zero's own Docker, or on arm64;
Authentik's sign-in, Let's Encrypt and HTTP/3 through Traefik; Kuma's walk
through the UI's own socket events, and `heartbeat.sh`.

## 7aa. Every pin at its newest release again — what was run, 2026-11-16

On 2026-11-16, once §7z's round had merged, the request was for everything to
be updated again and the estate's security then audited (§7ab). This
repository's moved: Traefik to v3.7.19 of 2026-11-12, Dozzle to v11.4.3 of
2026-11-13, and the CrowdSec plugin to v1.8.2 of 2026-11-14; two tags named
newer builds, `postgres:18-alpine`'s index, of 2026-11-12, and
`ubuntu/squid:7.2-26.04_edge`, of 2026-11-15; and Renovate moved to 44.240.0,
built 2026-11-16. The standby's AdGuard Home and Unbound, and every host
package in `../tools/host-packages.txt`, are still current. Three are younger
than the three days Renovate waits — the plugin, Squid's build and Renovate
itself — and moved now because every pin was asked for now. The VMs'
moves, the media VM's Dozzle agent among them, are in their own records.

Read:

- **Traefik v3.7.19**, §5's row: golang.org/x/crypto to v0.59.0,
  klauspost/compress to v1.20.4 under `compress`, and quic-go to v0.65.0 for
  HTTP/3, with two pages of documentation; no file this tree cites changed.
- **Dozzle v11.4.3**, §5's row: an agent now refuses a hub's container
  actions and shell when its own `DOZZLE_ENABLE_ACTIONS` and
  `DOZZLE_ENABLE_SHELL` are set to false, which the media VM's now are;
  agents and remote hosts unreachable at start are retried; and an interval
  for the automatic image check, which is off here.
- **The plugin v1.8.2**, §5's rows: `forwardedHeadersTrustedIPs` names the
  peers whose forwarded header it reads, every peer's while unset, which
  Traefik's deletion of `X-Forwarded-For` keeps inert here; AppSec's
  `http_status` decides its answer, a 401 or any status but 200 and 403 falls
  to `crowdsecAppsecFailureBlock`, and 502, 503 and 504 count as unreachable;
  `crowdsecAppsecExcludedLocations`, unset; and an IPv6 zone stripped from the
  client's address. Every citation in `crowdsec.yaml.tmpl`, `validate.sh`,
  `setup.sh`, `smoke.sh` and the rows moved to v1.8.2.
- **PostgreSQL's and Squid's builds**: Postgres's new index names the amd64
  and arm64 manifests the old one named, `fa1b61f5…` and `aea69253…`, so
  nothing the Pi runs changed; Squid is 7.7 still.
- **Renovate 44.240.0**: `--strict` validation asked for no migration.

Run, on a test host with Docker 29.9.2, removed afterwards:

- **Traefik v3.7.19 with the plugin at v1.8.2**, as v3.7.18 was (§7z), the
  stand-in LAPI banning 192.168.0.50 as well, an address of `LAN_SUBNET` held
  on the test host's loopback, and four requests more. The same 45 routers,
  39 services and 20 middlewares, every one enabled; the plugin loaded; the
  same error and warning lines; compression, the ban, AppSec's refusal, the
  dot-segment paths and the access log's lines as at v3.7.18. The banned
  192.168.0.50, inside `clientTrustedIPs`, passed, 200, and AppSec's refused
  path from it reached the backend, 404. 127.0.0.2, banned, naming 127.0.0.1
  in `X-Forwarded-For`, got 403; 127.0.0.1 naming 127.0.0.2 in
  `X-Forwarded-For` or `X-Real-Ip` got 200; and 127.0.0.1 naming
  192.168.0.50 on AppSec's refused path got 403. A forged header moved no
  verdict either way.
- **Dozzle v11.4.3**, as v11.4.2 was: both healthy, both hosts listed with
  their containers, a ticking container's log read through each, and from
  each proxy the same calls with the same answers, `/networks` and
  `/system/df` refused 403 among them. Then an agent reaching Docker's socket
  directly, behind a hub with actions on: with the two settings false the
  hub's restart answered 500, `PermissionDenied`, "actions are disabled on
  this agent", and the container did not restart; with them unset it
  answered 204 and the container restarted.
- **`ubuntu/squid:7.2-26.04_edge`'s new build and the one before it**, each
  parsing the configuration rendered from `tests/fixtures/gateway.env`: exit
  0, the same five warnings, the four ranges the fixture's subnets overlap
  and `Via` off, and no error.
- **Renovate 44.240.0** on a copy of this tree: `--strict` validation passed;
  a local extract found what 44.237.3's did, 56 images in 25 Compose files,
  ten Dockerfiles, seven Actions references, the household job's two npm
  entries, and eleven by this repository's own managers.

- **CI on Ubuntu 26.04**, in an `ubuntu:26.04` container with the tools its
  workflow installs, apt through the test environment's proxy over HTTPS alone:
  ShellCheck over every script, clean; `tools/estate.py check`, every check
  OK; and `tests/validate.sh --strict --pull` for all six runs under Compose
  5.7.1, each exit 0 with no FAIL, this one 110 OK and with failover 113.

Changed with it: §5's rows for each, gap 8's list of what was re-verified,
and the citations of every file that moved.

Not run: any release on the Pi's or the Zero's own Docker, or on arm64;
Authentik's sign-in, Let's Encrypt and HTTP/3, whose quic-go moved, through
Traefik.

## 7ab. The estate's security audited — what was run, 2026-11-16

On 2026-11-16, the request was for the estate's security to be audited once
§7aa's round was made. The findings, their evidence and their options are
`../docs/security-audit-2026-11-16.md`; this records what was run for it. One
finding was this tree's own and is closed: eleven services here kept Docker's
default capabilities, `NET_RAW` among them, and `config-render` ran without
`no-new-privileges` (§5, the `NET_RAW` row). The rest are open, each with its
options there and in gap 44.

Read: every directory's Compose model with every profile on, a line per
service of its user, root, capabilities, privileges, namespaces, devices,
socket mounts, ports, limits and health check; the three workflows' triggers,
permissions and Actions; every Dockerfile's downloads; the TLS options and
headers; and every script and Makefile for a password, token or key passed
on a command line, of which none was found. wg-easy 15.5.0's image links
`iptables` to `iptables-legacy`, which opens a raw socket for its masquerade
hooks, so it keeps `NET_RAW`.

Run, on a test host with Docker 29.9.2, removed afterwards:

- **Trivy 0.76.2** over every image the five directories pin, 58
  references, each pulled by digest from its registry, for HIGH and CRITICAL
  findings with a fix: arm64 for the Pi's and the Zero's, amd64 for the VMs'.
  Clean: Traefik, Squid, Unbound, AdGuard Home, adguardhome-sync, Dozzle,
  Vector, Alpine and BusyBox here, and SearXNG, BentoPDF, Homarr,
  qBittorrent, Valkey, openGym and Wallos there. The most were FlareSolverr's
  39 CRITICAL and 2,030 HIGH, Chromium 152's, and the audit's page ranks the
  rest.
- **Traefik v3.7.19 with every capability dropped but `NET_BIND_SERVICE`**,
  through §7aa's harness: its 25 answers, the plugin, routers, compression,
  bans, AppSec, forged headers and access log, the same as with Docker's set.
- **Dozzle v11.4.3's hub with every capability dropped**, through §7aa's
  harness beside the agent: healthy, both hosts listed, a container's logs
  read through each, the proxies' answers as before; only the counts of
  calls differed, for the scans' containers then running on the test host.
- **`docker-socket-proxy` v0.5.0 with this tree's template and environment**:
  with Docker's set, with every capability dropped, and with every
  capability dropped on a read-only root with `/tmp` and `/run` on tmpfs,
  `/_ping`, `/version`, `/containers/json` and `/events` answered 200 and
  `/images/json`, `/networks`, `/info` and a `POST` 403. Read-only with `/tmp`
  alone, HAProxy could not write its pid file and exited.
- **AdGuard Home, Postgres 18, CrowdSec v1.8.2, Unbound 1.26.2 and Vector
  0.61.0**, each with Docker's set and with `NET_RAW` dropped, asked what the
  stack's health check asks: each passed the same either way, Unbound on this
  tree's `unbound.conf`. CrowdSec first exited at both, wanting its data
  volume, then found 127.0.0.1:8080 held by §7aa's stand-ins, and passed
  once given the one and freed of the other.
- **`tests/validate.sh --strict --pull`** in Ubuntu 26.04, as CI runs it: this
  one 111 OK, 114 with failover, and the standby 19, each with the new check;
  with Traefik's `cap_drop` taken out here, and Unbound's there, `--strict`
  failed each on that check alone.

Changed with it: the stacks of both, §5's rows for wg-easy and the `NET_RAW`
rule, `docs/03-security.md`'s Capabilities, gap 44, and the standby's own row
and records.

Not run: any of it on the Pi or the Zero, or on arm64; wg-easy with any
capability dropped.

## 7ac. The audit's open choices decided — what was run, 2026-11-16

The security audit's open choices were settled on 2026-11-16. Decided, on
`../docs/security-audit-2026-11-16.md` and in gap 44: FlareSolverr rebuilt
over Debian's current Chromium, its browser checking certificates (finding
2, the media VM's records); images published from `dev` and `main` alone,
any other branch building them (finding 3); and a PID limit of 2048 on
every service of the estate, memory limits decided against until each is
measured on its host (finding 7; §5, its row). Two errors of §7ab's page
are corrected there: Debian's Chromium was 156.0.8078.79, not 156.0.8078.73,
the release Trivy names as the first to fix some findings; and finding 3's
recommended branch filter would have stopped the branch builds that fail a
Renovate request whose release breaks a patch (`../docs/upstream.md`), and
binds no branch that edits the workflow, since a push runs the workflow
file it carries, `permissions` included. Gap 44 here and the media VM's gap
46, which §7ab's round ran onto the item before each, are split.

Run, on the test host, Docker started for each run and stopped after it,
the daemon §7aa and §7ab ran on having been stopped at its two-hour limit:

- **`tools/images.sh`'s modes**, on a scratch directory whose stack builds
  one image, against a registry that does not answer: `--build` built it
  and tagged it with its reference, publishing nothing, exit 0; `--push`
  built it and failed to publish, exit 1; `--list` named it; an unknown
  mode gave the usage, exit 2. The workflow parses with its two jobs,
  `publish` on `dev` and `main` with `packages: write`, and `build`
  elsewhere with `packages: read`. Neither ran on GitHub, which has started
  none of this repository's jobs since 22:07 UTC on 2026-11-15, Renovate's
  scheduled run among them.
- **Task counts**, processes and threads together, of the estate's busiest
  images, each started with Docker's defaults and the least each needs on a
  test host with 4 vCPUs, as the Pi has, and read six to eight times over
  about half a minute: at rest, Dispatcharr 65, Tdarr 56, Jellyfin 29, Sonarr
  25, Seerr 22, qBittorrent, Homarr, Authentik's worker and its Postgres 20,
  Authentik's server 18, MariaDB 13, Ghostfolio 11, Traefik, CrowdSec and
  Ghostfolio's Postgres 9, AdGuard Home, Valkey, ConvertX and SearXNG 8,
  FlareSolverr 7, Vector and Monica 6, Unbound 2 on this tree's
  `unbound.conf`; and FlareSolverr 128 while it loaded a page, the most seen.
  Dispatcharr, CrowdSec, Vector and SearXNG first exited for want of a volume,
  the hub, a configuration and an IPv4 bind, and were read once given each;
  Authentik was read once its server answered ready, 97 seconds after it
  started on an empty database, its worker having reached 26 while it
  migrated. 2048 is Podman's default for every container, sixteen times the
  most seen.
- **`tools/host-health.sh`** beside two BusyBox containers: it named the one
  at 9 tasks of its PID limit of 10, past 75 per cent, and passed the one
  at 1 of 2048; with Docker stopped, a note, not a breach.
- **Each `validate.sh`** with one limit taken out, Traefik's here,
  Unbound's on the standby, and an `x-hardening`'s on each VM: each failed
  on that check alone, naming the services it left without one.
- **`tests/validate.sh --strict --pull`** in Ubuntu 26.04, as CI runs it,
  with ShellCheck and `tools/estate.py check` clean: the standby 19 OK, the
  media VM 17, apps 16, personal 16, this one 111 and 114 with failover,
  none failing. Its container needs root's capabilities, as a runner's root
  has them: without, netlink refused `nft -c` and `keepalived -t`.

Changed with it: §5's row, `docs/03-security.md`'s Capabilities, gap 44,
`.github/workflows/images.yml`, `tools/images.sh`, `tools/host-health.sh`
and each host's `HEALTH_PIDS_PCT`, the standby's row and records, and the
root's registry, upstream and README pages.

Not run: any of it on the Pi or the Zero, or on arm64; the workflow on
GitHub; a service under its peak load.

## 7ad. CI, publishing and Renovate within the month's Actions minutes — what was run, 2026-11-17

§7ac's round merged and, with the account's Actions minutes for the month spent,
CI was to run only on a pull request into `main` (the root AGENTS.md §6, its
row). `.github/workflows/ci.yml` now starts on a pull request into `main`, and
by hand; the Images workflow builds on a pull request into `main`, publishes on
a push to `dev` or `main` as §7ac left it, and starts on no other push. Every
push to every branch had run CI's seven jobs, and the minutes were spent by 15
November: from 22:07 UTC that day no job started, Renovate's nightly run among
them. A pull request into `dev`, Renovate's included, is now proved by
`tests/validate.sh --strict` and `python3 tools/estate.py check` run locally,
and the pages that said CI ran on every push say so: the root README, AGENTS.md
§4, the registry and upstream pages, `renovate.json5`, `renovate.yml`'s token
note, whose reason is now that `GITHUB_TOKEN` may not change a workflow, and
`tools/images.sh`.

Run: both workflows parsed, and actionlint 1.7.12 found nothing in their
triggers, conditions or permissions, naming only the `ubuntu-26.04` label,
which it predates and on which CI ran green on 2026-11-13. On a pull
request into `main` the `publish` job's condition is false and `build`'s
true; on a push to `dev` or `main` the reverse; by hand on another branch,
`build` alone. `tests/validate.sh --strict` and `tools/estate.py check` as
§7ac ran them.

Then, the same day, the request was for Renovate weekly and publishing
from `main` alone. `renovate.yml` runs on Mondays at 03:47 in Brisbane,
Sunday 17:47 UTC, inside the hours `renovate.json5` gives the week's digest
refresh, Monday's first six; a run outside them would never propose it. The
Images workflow publishes on a push to `main` alone, the merge of a pull
request CI checked, and builds on that pull request, or by hand on any
other branch. The hosts deploy `dev`, so between releases a host builds
itself any image whose inputs `main` has not published, as before
2026-11-06, and pulls again once `dev` is released.

Run: the cron's next three firings, read in Brisbane's zone, fell on
Mondays at 03:47, each inside the digest window. Each job's condition, for
a pull request into `main`, a push to `main`, and a run by hand on `main`,
`dev` and another branch: `publish` on the push and the hand's run on `main`
alone, `build` on the rest. actionlint again, as above, and
`tools/estate.py check`; nothing any `validate.sh` reads changed.

Not run: any of the three workflows on GitHub, whose jobs start again when
the minutes reset or the limit is raised.

## 7ae. Every pin a third time, Sydney's time, and Renovate on a host weighed — what was run, 2026-11-19

On 2026-11-19, once §7ad's changes had merged, the request was for another
update of everything, for Sydney's time in place of Brisbane's as the
default, and for whether Renovate could be moved onto the estate's own
hosts. This repository's moved: Uptime Kuma to 2.5.12 of 2026-11-17, Vector
to 0.62.0 of 2026-11-16, and Renovate to 44.252.8 of 2026-11-19; on every
host, Docker Engine, its CLI and rootless extras to 29.10.0 of 2026-11-16
and Compose to 5.8.0 of 2026-11-17, which CI now runs at its own checksum;
and two tags named newer indexes, `traefik:v3.7.19`'s, naming the amd64 and
arm64 images it named before, and Authentik's `postgres:18-alpine`, rebuilt
on 2026-11-18. The standby's AdGuard Home and Unbound, the CrowdSec agent,
its bouncer, containerd and buildx are current. Kuma, Compose and Renovate
are younger than the three days Renovate waits, and moved now as asked. The
VMs' moves are in their own records.

Read:

- **Uptime Kuma 2.5.12**, §5's rows: its 3 commits. jsonata, which the
  JSON-query monitors evaluate, now runs in a `node:vm` context of its own,
  a second, 500 frames and 10,000 items to an expression
  (`server/jsonata-sandbox.js`), as jsonata 2.2.2 and older reach the
  host's `Function` from one (jsonata#859); jsonata stays 2.2.0, as
  protobufjs 7.2.6 and node-tar 6.2.1 do, and liquidjs moves to 10.30.1.
  Nothing else under `server/` changed but where `evaluateJsonQuery` comes
  from; no migration, setting or socket.io event the script uses; Node
  stays 22.23.5. Its page's script is now `index-Jx5YQFgc.js`, still asking
  jsDelivr for the flag font alone. Every citation of 2.5.11 moved.
- **Vector 0.62.0**: of six breaking changes, one touches a configuration
  file, which is now parsed before any variable is substituted; this stack
  substitutes none in Vector, `render.sh` writing the values, and the rest
  are metrics nothing here reads and a MongoDB source. A sink that keeps
  failing now logs at error every tenth retry, so a remote log host that is
  down shows in Vector's log. The default fingerprint
  (`src/sources/file.rs:317-332`), the four Docker calls
  (`src/sources/docker_logs/mod.rs:444-803`, bollard 0.20.2), how it
  resumes a followed container a second before its last line (`log_since`
  and `new_event`, L1028-L1033 and L1069) and the file sink's offset
  (`src/sinks/util/mod.rs`, `timezone_to_offset`) are 0.61.0's; §5's two
  rows and the template's citations moved.
- **The two new indexes**: Traefik's names `44b61e76…` and `c9913a1d…`, the
  amd64 and arm64 images of 2026-11-13 it named before, so nothing the Pi
  runs changed. Postgres's names images built on 2026-11-18, Alpine 3.24.4
  and PostgreSQL 18.7 as before, with the same packages but the build's own
  marker.
- **Docker Engine 29.10.0**, its notes and the source of what changed for
  this estate. Loopback registries stop being insecure once
  `insecure-registries` is set, which no host sets. The default seccomp
  profile now refuses twelve old socket families, AX.25 to CAIF, and
  AppArmor's the eleven it can name; every container here keeps UNIX,
  INET, INET6, NETLINK and PACKET. The embedded DNS falls back to the
  host's loopback when the host's `resolv.conf` names no server
  (`daemon/libnetwork/internal/resolvconf/resolvconf.go`), which never
  applies here, every host's `daemon.json` naming `dns`. The nftables
  backend's fixes touch no host, each keeping iptables, and the API's move
  to 1.57 no client here, each negotiating down. It crosses a minor
  release, so each host's `make reload` stops and starts its containers
  (§7y).
- **Compose 5.8.0**: its 54 commits. `--wait` no longer implies `--detach`,
  and every `--wait` here passes `-d` with it, so nothing streams logs;
  `up` recreates a stopped container whose network was removed; `down -v`
  with services named keeps volumes others use; and jobs, for an engine
  extension nothing here enables. Its own
  `docker-compose-linux-x86_64.sha256`, which CI checks, is `b8840f50…baf6`.
- **Renovate 44.252.8**: its deb datasource still asks for `Packages.gz`
  alone (`lib/modules/datasource/deb/packages.ts`), so Chromium's floor
  stays with the media VM's `check-tags.sh`, as `renovate.json5` says.

**Sydney's time.** The gateway's and the standby's `.env.example` and their
fixtures named `Australia/Brisbane`, and the VMs' `Australia/Sydney`; all
five now name Sydney, and `renovate.json5` reads its schedule there.
Sydney keeps daylight saving, UTC+11 from the first Sunday in October to
the first Sunday in April and UTC+10 otherwise, where Brisbane keeps
UTC+10. What follows from it:

- Renovate's cron is UTC, Sunday 17:47: Monday 04:47 in Sydney under
  daylight saving and 03:47 without, each inside the digest group's
  `* 0-5 * * 1`. `renovate.yml`'s comment and the root AGENTS.md row say
  so, and keep the run inside Monday's first six hours in either season.
- Vector cuts the archive's days at the offset it read when it built the
  sink, so after each change of season, until it next starts, a day
  directory turns at 23:00 or 01:00; `vector.yaml.tmpl` says so.
- A host's `.env` keeps its own `TZ` until edited, and each host's clock its
  own zone: the example is what a new host starts from, and docs/08-proxmox.md
  names Sydney for the Proxmox installer.

**Renovate on a host**, weighed in the architecture review's
§6. Renovate has not yet run here: the workflow's nine runs from 2026-11-06
to 2026-11-14 each stopped at its check that `RENOVATE_TOKEN` is set, and
the tenth, on 2026-11-15, found no runner, the month's minutes spent. Run
from its own image as a host would run it, `--platform=local` and
`--dry-run=lookup`, with no token: 44.240.0 over dev's tree in 44 s, at
most 686 MiB and 13 processes, proposing twenty of this round's
twenty-one moves, Prowlarr's major among them for the dashboard; 44.252.8
over this tree in 46 s, at most 688 MiB, reading 91 pins and proposing
none, its image 2.01 GB, for amd64 and arm64 alike. Without a token it
skips only what lives on GitHub: the Actions' digests and the CrowdSec
plugin's module. A host would need the token all the same, pushing branches
and opening pull requests, workflows among them, held there between runs
rather than lent to one job; it would save a run of a few minutes a week.

The move it missed, SearXNG's, it could never have proposed: Docker
versioning reads the commit after SearXNG's date as a flavour, so no later
build is ever in the pin's shape. Nor can it read Jellyfin's
`version-12.4ubu2604` or Bookshelf's `softcover-v0.4.21.182` as versions, so
it would only ever refresh their digests. `renovate.json5` now orders the
three by regular expressions, as their `check-tags.sh` does: 44.252.8's
validator passed the file, its lookup of dev's tree proposed SearXNG's
2026.11.19-368baa340 beside the other twenty and read the other two tags,
and its lookup of this tree proposed nothing.

Run, on a test host with Docker 29.9.2, removed afterwards:

- **Uptime Kuma 2.5.12**, built here as `images/uptime-kuma` builds it, its
  bundle naming jsDelivr nowhere: 2.5.11 converged from empty, then 2.5.12
  over its volume, where the converge changed nothing and `--check` and a
  push passed once Kuma answered, and 2.5.12 from empty, where the converge
  made the status page and `--check` passed; §7 item 26's walk passed, and
  Kuma logged no error.
- **Vector 0.62.0**, as 0.61.0 was (§7t), on this tree's rendering of
  `vector.yaml` and, with a test `LOG_REMOTE_URL`, `remote.yaml`, behind the
  socket proxy as `core.yaml` runs it, its policy and environment:
  `vector validate` passed at both releases, and 0.61.0, 0.62.0, 0.61.0 and
  0.62.0 took over the access log's checkpoint in turn, each healthy, while
  the log grew five lines a second throughout. Run twice: of the 518 and
  515 lines written, none was missing, and one, written about when 0.62.0
  stopped, was archived twice in the second run, which the file source's
  delivery at least once allows. Of three containers, 300 lines written at
  once were archived once each, a line written twice a second apart twice,
  and a container that wrote three lines a second apart and exited ten
  seconds later had each archived once. Over ten sample lines in Traefik's
  JSON, `&` as `\u0026`, the log host's copy carried none of nine
  credentials, each `REDACTED` (`api_key`, `itoken`, `code`, `state`,
  `token`, Ghostfolio's `/auth/eyJ…`, `id_token_hint`, `token_type_hint`,
  and a later `token`), and `q=tokenomics`, `/api/v1/auth/anonymous` and
  `/en/authors/eyJunk` whole; the local archive kept all nine. The host saw
  `LOG_REMOTE_TOKEN` as `Authorization`. In the second run neither release
  logged anything at warn; in the first, containers made and removed beside
  it by another test left Docker errors in its log while they lasted.
- **Traefik v3.7.19's new index** through §7aa's harness on this tree's
  rendering: the same 45 routers, 39 services and 20 middlewares, every one
  enabled; the plugin loaded; compression, the ban, AppSec's refusal, the
  forged headers, the dot-segment paths and the access log's lines as at
  §7aa. The banned address inside `LAN_SUBNET` was not tried: 192.168.0.50
  was not on the test host's loopback, and its two requests did not connect.
- **Authentik 2026.8.5 on the rebuilt Postgres**, with the stack's
  variables: ready in 87 s after 777 migrations, and among 827 indexes none
  of the kinds 18.7's notes ask to be rebuilt; it logged nothing at error.
- **The host packages**, in Debian 13 under systemd as the media VM: dev's
  pins installed and held, then this tree's: docker-ce, its CLI and
  rootless extras from 29.9.3 to 29.10.0 and Compose from 5.7.1 to 5.8.0,
  each held; a second run moved nothing, and `--check` passed, seven OK.
- **Renovate**, as above.
- **CI on Ubuntu 26.04**, in an `ubuntu:26.04` container with the tools its
  workflow installs and Compose 5.8.0 at its checksum: ShellCheck 0.11.0
  over every script, clean; `tools/estate.py check`, every check OK; and
  `tests/validate.sh --strict --pull` for all six runs, each exit 0 with no
  FAIL, this one 111 OK and with failover 114.

Changed with it: §5's rows for Kuma and Vector, gap 8's list, gap 26's walk
and gap 44's Kuma clause, the security audit's findings 4 and 5, the
architecture review's §6, `renovate.json5`'s versioning of the three tag
shapes, and the citations of every file that moved.

Not run: any release on the Pi's or the Zero's own Docker, or on arm64;
Docker 29.10.0's engine itself, the test host running 29.9.2; Kuma's
JSON-query monitors, none of which is declared here; and Renovate with a
token, on GitHub or on a host.

## 7af. Renovate on a VM of its own — what was run, 2026-11-19

§7ae's assessment was answered the same day: Renovate on a VM of its
own, and the workflow kept for runs by hand. The VM is a sixth directory,
`renovate/`, built as the other VMs are, and its own records hold what was
run on it (renovate/docs/records.md, item 1). What changed across the
estate:

- **Renovate's pin moved into `renovate/compose.yaml`**, as a service under
  a profile of its own that only `docker compose run` starts, so
  `tools/estate.py` holds its tag and digest, `docs/facts.md` lists it, and
  `renovate.json5`'s Compose manager moves it; the regular expression that
  found it in `renovate.yml` is gone. `renovate/scripts/run.sh` runs it,
  the token from the VM's `.env`, or from the workflow's environment there.
- **The workflow runs by hand alone**, through that script on that file,
  its schedule gone, since a second Renovate beside the VM's would push
  over its branches. `renovate/`'s `validate.sh` fails it with a schedule,
  an image of its own, or another script, and holds the VM's run, Monday
  04:47 in Sydney in either season, to `renovate.json5`'s timezone and
  digest schedule.
- **The token's permissions are Renovate's own list at its pin**
  (`lib/modules/platform/github/readme.md` at 44.252.8): Commit statuses
  and Dependabot alerts beside the four the workflow's comment named.
- **The host's budget**: §10's table and media/docs/01-proxmox.md carry the
  VM, 1 core, 1.5 GiB ballooning down to 512 MiB, and 8 GiB of the thin
  pool, which takes the guests' maxima further past the host's memory and
  the pool (renovate/docs/gaps.md, item 2).
- **The root's pages**: the layout, the Renovate row and the CI row of
  AGENTS.md, the README, the architecture review's §6, `docs/secrets.md`,
  `tests/validate.sh`, CI's ShellCheck loop and matrix, `tools/estate.py`
  and `tools/host-packages.sh` and its list, each naming the sixth
  directory.

Run: CI on Ubuntu 26.04, as §7ae ran it, with `renovate/` in its ShellCheck
loop and matrix: ShellCheck clean; `tools/estate.py check`, every check OK,
66 image references pinned and `docs/facts.md` listing Renovate's; and
`tests/validate.sh --strict --pull` for all seven runs, each exit 0 with no
FAIL, `renovate/`'s 13 OK. The VM itself, in Debian 13 under systemd beside
stand-ins: renovate/docs/records.md, item 1.

Not run: Renovate against GitHub, for want of the operator's token, here or
on GitHub's runner.

## 7ag. The standby made optional, the installers' progress bar and Conventional Commits — what was run, 2026-11-19

The same evening, the request was for the DNS fallback, the Zero, to be
optional, for a progress bar in the installer, for commits in Conventional
Commits' form, and for the items left open to be followed up. What changed:

- **The standby is optional across the estate** (the root AGENTS.md, §2 and
  §6). Failover was already off while `DNS_VIP` and `STANDBY_LAN_IP` are
  empty, and keepalived, the standby's firewall rules, the sync, its
  monitors and the hand-offs were already gated on them. Three things still
  leaned on the Zero: `make validate` compared this directory with
  `standby/` whenever it sat beside it, so a Pi without a standby was held
  to files no host ran; `make smoke` noted daily that nothing mirrored this
  Pi to a standby that did not exist; and the root's pages counted the Zero
  among the machines. With failover off the parity check now compares
  nothing and says it is not needed, the smoke note goes, and the pages say
  the Zero is optional; with failover on nothing changed. The dashboard's
  tile and `renovate.json5`'s notes ask for nothing of a standby that is
  not there. `tests/validate.sh` runs the gateway with failover off and no
  `standby/` beside it, so a change that makes the Pi need the Zero fails;
  the failover run compares the two as before (decision row "The standby
  is a directory of its own", amended).
- **Each installer draws a progress bar**, `tools/progress.sh`, sourced by
  all six `setup.sh`: each step's heading carries its number among the
  run's, a bar of the steps done and the time taken, with what the step
  does on the line below, and the run ends with the bar full or where it
  stopped. It prints whole lines alone, so scrollback, prompts and logs are
  as they were, and ASCII off a terminal. The standby's driver now selects
  its steps before it runs them, as this one does, and its check of a
  step's name is this directory's loop: it piped into `grep -q`, whose
  early exit under `pipefail` could reject a real step now and then.
- **Commits in Conventional Commits' form** (the root AGENTS.md, §5), and
  Renovate's with them: `build(deps): move …`, `ci(deps)` for an Action,
  its first word in lower case and the names' capitals kept.
- **Renovate's clone in memory**, so a run killed partway leaves no token
  on its VM's disk (renovate/docs/records.md, item 2).

Run, on a test host:

- **`tests/validate.sh gateway gateway-failover`** on this tree: the first,
  failover off and `standby/` moved aside, passed with the note that
  parity is not needed, 102 OK; the second compared every line of the
  parity check, 112 OK.
- **Each installer's `--dry-run`**, as an account that is not root, through
  a pseudo-terminal in `C.UTF-8` and through a pipe: the bar in block
  characters and bold, then in ASCII with no escape sequence; the
  gateway's from its bouncer step, five steps, the standby's from failover,
  three. A failing step, the Renovate VM's validate with no `.env` and the
  standby's, ended with the bar where it stood and the command to resume
  from; a checkout without `tools/` stopped before any step, naming the
  command that adds it. The standby refused a step that does not exist.
- **Traefik v3.7.19's new index, the trusted and banned LAN address** §7ae
  could not try, through its harness with 192.168.0.50 held on the test
  host's loopback, banned by the stand-in LAPI and inside
  `clientTrustedIPs`: 200, and AppSec's refused path from it reached the
  backend, 404, without AppSec being asked; the same as §7aa found before
  the image was rebuilt under its tag. The rest as at §7ae: 45 routers, 39
  services and 20 middlewares, every one enabled, the plugin loaded, and
  the same error and warning lines.
- **Renovate's validator and a lookup** of the tree: renovate/docs/records.md,
  item 2. The lookup found AdGuard Home v1.0.0, a major release of that
  day, which the Pi and the standby pin together: Monday's run proposes it
  once it is three days old, and its notes want reading before it moves.
- **CI on Ubuntu 26.04**, as §7af ran it: ShellCheck clean, `tools/progress.sh`
  among the scripts; `tools/estate.py check`, every check OK; and
  `tests/validate.sh --strict --pull` for all seven runs, each exit 0 with
  no FAIL under Compose 5.8.0: this directory's 103 OK with failover off
  and no `standby/` beside it, noting that parity was not needed, and 114
  with it on, eight of them the standby's parity; `renovate/`'s 13, the
  clone's tmpfs and its mode among them.

Not run: either change on a host; Renovate against GitHub, for want of the
operator's token.

## 7ah. AdGuard Home v1.0.0, every pin again, the Proxmox host made optional and Renovate on the dashboard — what was run, 2026-11-19 and 2026-11-20

The request was for AdGuard Home's update and every other pin's, for the
Proxmox PC to be optional at setup and added later, for Renovate on the
admin dashboard, and for whatever was still open to be followed up. Each
release below is younger than the three days `make check-tags` waits, and
moved now as asked; a survey on 2026-11-20 found every pin current or held.

**AdGuard Home v1.0.0**, a major release of 2026-11-19, on this Pi and the
standby together. Read at its tag against v0.107.80, for every call the
scripts make: the APIs it removes are none they call; `/control/dns_config`
now refuses an empty `upstream_mode` (`internal/dnsforward/http.go`
L261–L276) and `dns_info` reads `"load_balance"`; Cloudflare's resolvers
are the default upstream and bootstrap (`dnsforward.go` L49–L51 and L56–L61,
`config.go` L474–L475), a configuration written earlier keeping Quad9's;
`ratelimit_whitelist`, read and ignored before, is applied
(`dnsforward/config.go` L400–L416); the schema is 35, with default DoH
routes (`home/config.go` L249–L254); dnsproxy is v0.86.0, its fall-back to
the system resolver unchanged (`upstream/upstream.go` L393–L419); the login
page and `ADGUARD_HOME_DEFAULT_WEB_PORT` are as they were (`home.go` L753).
adguardhome-sync v0.9.6 reads it: it never calls `QueryLog()`, and asks for
v0.107.68 at least. Every citation moved, and the pages saying Quad9 is the
default now say Cloudflare's. Run, on a test host, both AdGuards beside each
other with this tree's scripts, the standby's `sb_dns` on a subnet of its
own joined to `gw_dns` without the service's alias, as two hosts are:

- **v0.107.80 on both, from nothing**: the gateway's wizard as the operator
  completes it, `adguard-filters.sh`, the standby's `adguard-setup.sh` twice and
  the first push, which found the standby matching this Pi in every mirrored
  section; both healthy, schema 34.
- **The standby moved first**, as docs/07-standby.md orders: the sync held,
  `dns_info.upstream_mode` read as `"load_balance"` there against the `""`
  the last push recorded, the guard's own message. **Then this Pi**: ready in
  5.06 s, where v0.107.80 took 3.5 to 3.8, `filtering/status` answering 404
  and DNS nothing until then, as at v0.107.80; `http_proxy` kept on both;
  the push passed without `FORCE`, the standby matching in every section, on
  v1.0.0, schema 35, both healthy. Its login answered 302 before the wizard,
  403 to a wrong password and 200 to the right one.
- **A standby rebuilt from nothing at v1.0.0**: the sync held on
  `dns_info.bootstrap_dns`, Cloudflare's four on the new standby against
  Quad9's in the last push, and `FORCE=1`, as a rebuilt standby's first
  push is, passed and matched.
- **The allowlist, by a burst of 40 queries**: v0.107.80 answered 5 whether
  the client was in `ratelimit_whitelist` or not; v1.0.0 answered 40 to the
  listed client and 5 to the other.
- **The standby's certificate**, as `adguard-setup.sh` sets it: the same at
  both releases — the two-step configure 200 each time, a self-signed
  certificate kept with a warning, port 3000 refused with 400 and
  `duplicated values: [3000]`, an Ed25519 key refused as `valid_key` false,
  and DoH served on 3443 with DDR advertising it.

**The Samsung blocklist moved.** NextDNS's `native-tracking-domains` list
for Samsung answers 404, so `adguard-filters.sh` failed it on both
releases in the runs above. HaGeZi's native Samsung tracker list replaces it
in `config/static/adguard/filters.tsv`, 201 rules when fetched; it was not
added through AdGuard in a run.

**Unbound 1.26.2 rebuilt under its tag** (its decision row): both digests,
with this Pi's file and with the standby's, passed `unbound-checkconf`,
answered `alive.gw-health` from inside and from a client on the network,
and gave no version, ran as 101:102 with `CapEff` 0 and logged no error.
**Dozzle v11.5.0**, the hub here and the media VM's agent (its decision
row): both healthy, both hosts listed, a container's logs read through
each, and the same Docker calls from each proxy with the same answers as at
v11.4.3, `/networks/bridge` and `/system/df` refused 403 as before.

**The Proxmox host optional** (docs/08-proxmox.md §13; the decision rows
"The Proxmox host and each of its guests are optional" and "Optional parts
of one file are `render.sh` blocks"). `PROXMOX_HOST`, each `VM_*_HOST` and
the DMZ's two hosts may each be empty, as `.env.example` now ships them.
Each routes file opens with `# requires:` on its address, the DMZ's split
in two for it; the dashboard's tiles and Uptime Kuma's groups, monitors and
refusals sit in `render.sh` blocks; `render.sh` derives `VM_HOSTS` and
`VM_CLIENT_IPS` from the VMs set, for `gateway.nft`'s new `vm_hosts` set,
empty with none, and `recovery-refused`, absent with none; `validate.sh`
requires none of them and judges each that is set; the updates summary
checks and counts only the VMs set; and `make smoke` asks Squid about the
router where it asked about Proxmox. Authentik's providers and clients stay
declared for a guest added later. Run:

- **`validate.sh`** on this tree in three shapes, failover off and no
  `standby/` beside it: with every guest set, 105 OK; with none, 79 OK,
  each VM's directory noted as not compared; with the media VM alone,
  89 OK. Before the change, the second failed 78 checks.
- **`nft -c`** on `gateway.nft` rendered with every VM, none and the media
  VM alone: each passed. **The blocks** rendered alike under the hosts'
  mawk 1.3.4 and busybox's awk in `config-render`'s Alpine 3.24: no Servers
  group with no guest, and the media VM's tile and pins with it alone.
  Uptime Kuma's declared monitors fall from 49 to 16 with no guest.

**Renovate on the dashboard** (docs/04-services.md, "Renovate on the
dashboard"; its decision row): two tiles in the Updates group, read every
six hours by `updates-summary.sh` over SSH from the Renovate VM's
`scripts/status.sh`, as `renovate-status`, with `RENOVATE_STATUS_KEY` made
by `make renovate-key` and no host key but `RENOVATE_HOST_KEY` trusted; and
a port monitor on that VM's SSH, which closes its gap 3. The VM is in every
list of VMs now, so dropped from sshd and wg-easy's API and refused the
recovery tools. Run, the VM as renovate/docs/records.md, item 3, records:
SSH from the Pi's address brought its document, the same document whatever
command was asked; a terminal and a forward were refused, the forward's
channel "administratively prohibited"; a host key that differs was
refused, and so was the key on another account. The summary's code read
each answer: a run that never happened, one that failed, with its end in
Sydney's time and the next run on Monday at 04:47, a refresh that GitHub
refused, and a host key that differs, each as its tile says it. Homepage
v2.8.0, in Chromium, drew both tiles from a summary of the fixture's.

**Monica's password check, found while its rebuild ran**: its default
rules look each new password up at `api.pwnedpasswords.com`, which the
personal VM's firewall drops, so every password set waited 10 seconds and
passed unchecked (personal/docs/records.md, its item of 2026-11-20).

**CI on Ubuntu 26.04**, as §7af ran it, now with an eighth run,
`gateway-pi`: ShellCheck clean, `renovate-key.sh` and the VM's `status.sh`
among the scripts; `tools/estate.py check`, every check OK; and
`tests/validate.sh --strict --pull` for all eight runs, each exit 0 with no
FAIL under Compose 5.8.0: this directory's 105 OK with failover off and no
`standby/` beside it, 116 with it on, the standby's copy of `render.sh`
compared, and 79 with no Proxmox host, its notes naming each guest not set;
the standby's 19, the media VM's 17, the apps and personal VMs' 16 each and
`renovate/`'s 13.

Not run: on the Pi or the Zero, on arm64; AdGuard v1.0.0's lists through a
night of real queries; the Renovate VM against GitHub, for want of the
operator's token; the tiles against a real Renovate VM.

## 7ai. The robot vacuum's names in AdGuard, and the hosts' floors kept moving — what was run, 2026-11-20

The request was for a blocklist for the Roborock Qrevo in AdGuard, and for
the hosts' other machine-level dependencies, ufw named, to be required up to
date. Asked how, they chose to allow the robot's cloud and block the rest,
for the robot alone, and to have the floors raised to Debian's newest
builds, `make reload` upgrading a host under one, `make smoke` failing it,
and the updates check reporting newer builds so that the floors move again.
No host runs ufw: each firewall here is an nftables table of its own, which
ufw's tables would fight.

**The vacuum's rules, read at v1.0.0.** A rule of Custom filtering rules is
matched against the client's own address (`internal/filtering/filtering.go`
L897–L904), so a rule naming the robot's reserved address reaches it alone,
the phones running the app untouched, and the standby sync mirrors it.
urlfilter v0.23.4, which v1.0.0 builds with, loads a pattern of `*` only with
a restriction such as `$client` (`rules/network.go` L295–L327), and ranks
an important rule over one without and an important exception over an
important block (L440–L495). Two ways to write "everything but these":
`$denyallow` on one blocking rule, or exceptions beside it. AdGuard checks
the CNAMEs in an answer against the rules unless an exception allowed the
question (`internal/dnsforward/process.go` L562–L564, `filter.go`
L116–L169), and Roborock's MQTT brokers resolve through CNAMEs to AWS load
balancers, so exceptions. `check_host` takes a `client` and applies that
client's own settings, a persistent client's filtering switched off among
them (`internal/filtering/http.go` L505–L594, `filter.go` L708–L723,
`internal/client/storage.go` L774–L810); `set_rules` replaces the list and
rebuilds the engine in the background (`http.go` L344–L358); the query log
matches a quoted term whole (`internal/querylog/searchcriterion.go`
L66–L79) and pages from its oldest entry (`search.go` L145–L172).

Run against AdGuard Home at this tree's pin on one Docker bridge standing in
for the IoT network: AdGuard at `.53`, a test upstream at `.5` answering
every name under `roborock.com` as a CNAME for an AWS load balancer, the
robot at `.20` and a phone at `.21`, each asking from its own address, and
`adguard-filters.sh` from this tree with `IOT_VACUUM_HOST` set:

- **Before the rules**, `make vacuum-report`'s run listed the robot's five
  names, its two outside `vacuum.txt` among them, and wrote nothing.
- **`--rules`** added the block after the operator's three rules, which stayed
  as they were, a blank line included, and proved it: a name outside the
  list refused the robot, each name in it allowed, nobody else touched.
- **Asked again**: the robot's `euiot.roborock.com` and
  `mqtt-eu-3.roborock.com` answered with their CNAMEs and addresses,
  `0.pool.ntp.org` and `time.google.com` answered, and
  `telemetry.example.net` and `www.google.com` answered `0.0.0.0` — the
  second although the operator's rules hold `@@||google.com^`. The phone had
  all of them answered.
- **The `$denyallow` way**, for the record: the robot's
  `euiot.roborock.com` answered `0.0.0.0`, logged as refused by that rule at
  its CNAME, and `0.pool.ntp.org`, which has none, answered.
- **Run again**, `present`. An exception deleted inside the block, as in
  AdGuard's UI: `--check` failed it, and `--rules` replaced the block. Two
  BEGIN marks: refused, the operator's rules untouched. A persistent client for
  the robot with settings of its own and filtering off: the proof failed and
  named the client; filtering on, it passed. A `vacuum.txt` with a name in
  capitals, one listed twice and one under another: each refused by line.
- **`IOT_VACUUM_HOST` emptied**: the block removed and the operator's rules
  kept; the robot's `telemetry.example.net` answered again.

**The floors, against the archive.** `tools/estate.py floors` reads trixie,
its point updates and its security suite at `deb.debian.org`, for amd64 and
arm64, and counts a build only once both architectures have it. Its version
comparison, dpkg's own algorithm, agreed with `dpkg --compare-versions` on
3,024 pairs, 3,000 of them random. At 11:51 UTC every one of the twenty
floors already stood at the archive's newest build, the security suite's
index last changed at 23:52 UTC the day before, so there was nothing to
raise. Three floors joined them, for what the estate configures or calls on
every host: `openssh-server` 1:10.0p1-7+deb13u4, which
`tools/host-baseline.sh` holds to keys alone, `unattended-upgrades` 2.12,
which it installs and checks, and `util-linux` 2.41.5-0+deb13u1, for
`setpriv` and `unshare`. On a copy of the list with three floors lowered,
keepalived's two lines among them, the tool named the three and `--write`
raised them to the archive's builds, the columns kept. The summary's code
read its answers — the floors at the archive, three passed, one with a
version too long for its tile, nine passed, the archive not read, a check
that failed or timed out, and no tool — each as the Host packages tile shows
it. `make reload` already upgraded a host under a floor and `make smoke`
already failed one, on every host.

**CI on Ubuntu 26.04**, as §7ah ran it: ShellCheck clean;
`tools/estate.py check`, every check OK, 32 packages listed; and
`tests/validate.sh --strict --pull` for all eight runs, each exit 0 with no
FAIL under Compose 5.8.0: this directory's 106 OK with failover off, the
vacuum's names among them; 119 with failover on, whose fixture now sets the
IoT network and the vacuum, so `iot.nft`, its walk and the vacuum's rules
are checked there; and 80 with no Proxmox host; the standby's 19, the media
VM's 17, the apps and personal VMs' 16 each and `renovate/`'s 13.

Not run: on the Pi or the Zero, or on arm64; against a Roborock, so the
names it asks beyond Roborock's and the time servers' are its report's to
find; the Host packages tile in Homepage itself, a dynamic list like the
gateway's beside it; the three new floors installed on a host.

## 7aj. Every pin a fifth time, Authentik's forward auth run again, and the estate audited — what was run, 2026-11-21

The request was for everything to be updated and shown to work, for the
estate's security to be audited, and for confirmation that it is safe to
run. A survey that day — every directory's `check-tags.sh`, Renovate's own
lookup at its pin, and `tools/estate.py floors` — found eight releases newer
than their pins, two images rebuilt under their tags and one host package;
each was read, moved and run as each directory's records say, every citation
moved where its file holds at the new release. Each release is younger than
the three days `make check-tags` waits, and moved now as asked. The Postgres
19 majors stay held, a pg_upgrade once there is data, and so does MariaDB
13, a rolling line. The one Action, `actions/checkout`, ShellCheck, CI's
Compose, the host bouncer and Debian's twenty-three floors were current.

**Authentik 2026.8.6** (its decision row): a maintenance release that no
advisory names, every file this directory cites byte for byte as at
2026.8.5 — `src/outpost/`, `authentik/lib/default.yml`, the blueprint
importer, `User.all_groups`, the userinfo view, the MFA stage,
`apply_blueprint` and the recovery command — its image on Node 26.12.1 and
FIPS Python 3.14.10-p1. Run on a test host from this directory's own
Compose files and the gateway fixture, `secret-files.sh` writing the
secrets: from empty, the server and the worker were healthy in 2 minutes
44 seconds; `authentik-blueprints.sh` converged in 220 seconds, disabling
the bootstrap blueprint as on any first install, and found Authentik
matching the blueprints; `--check` named only `akadmin`'s missing second
factor, as on any first install; and `make smoke`'s outpost check, cut
from `smoke.sh` as it stands, sent all thirty-two forward-auth hosts to
sign in, with no session, with the cookie's signature altered and with the
cookie as issued.

**docker-buildx-plugin 0.39.1** on every host: BuildKit 0.35.1 vendored and
nothing else, read and not run.

**The floors tool, and media's Chromium check, bounded.** Each expanded the
Debian index's xz stream whole, so a broken or hostile one could take the
Pi's memory with it, every six hours. `tools/estate.py` now refuses a
stream that would expand past 256 MiB, and media's check past 64 MiB: a
44 KiB stream that expands to 300 MiB was refused, and the real indexes
read as before.

**The estate audited** (`../docs/security-audit-2026-11-21.md`). Trivy 0.76.2,
its database of that morning, scanned the 58 references for HIGH and CRITICAL
findings with a fix, the Pi's and the Zero's for arm64 and the VMs' for amd64,
60 scans, 20 of them clean, every image on the boundary among them; each tag,
asked again after the moves, still named the digest pinned. Each critical
finding was read against its image's own configuration: PrivateBin's PHP
8.5.12, fixed in upstream's nightly and not yet under the `2.1.1` tag pinned,
and November's nginx advisories in IT-Tools and Dispatcharr, which the moves
of CyberChef and Homarr took, are reached by nothing here. Two findings were
this tree's own and are closed: the bound above, and qui's problem reports,
off and held off by media's `validate.sh`; Wallos 5.11.3 closed a third. The
2026-11-16 audit's open findings stand, as gap 44 here and media's gap 46 give
them.

**CI on Ubuntu 26.04**, as §7ai ran it: ShellCheck clean, which it was not
until the second run, the bound's first comment in media's `check-tags.sh`
having closed its quoted Python early; `tools/estate.py check`, every check
OK; and `tests/validate.sh --strict --pull` for all eight runs, each exit 0
with no FAIL under Compose 5.8.0: this directory's 106 OK with failover off,
119 with it on and 80 with no Proxmox host; the standby's 19, the media VM's
17, the apps and personal VMs' 16 and 16, and `renovate/`'s 13.

Not run: on the Pi, the Zero or the VMs, or on arm64; Homarr's
integrations and its sign-in, which wait on Authentik's discovery; the
buildx package on a host.

## 7ak. The Omada switch in the docs, every pin a sixth time, and two blind spots in the tag checks: what was run, 2026-11-23

A new cabling was reported on 2026-11-23, with a request for every service and
dependency to be updated and for the docs and diagrams to follow, with no em
dash or semicolon in user-facing text and no link to a chat session anywhere.

**The cabling.** An Omada managed switch now carries the spare Wi-Fi router,
which is the IoT network's access point, the docks of work laptops 1 and 2,
PC 1, PC 2, the TV, and an unmanaged gigabit switch with the Steam Machine
and the PlayStation 5. The Proxmox host, the main Wi-Fi router and the Pi
stay on the router's own ports, and the modem on its WAN port.
docs/05-router.md §4 now describes that, with a diagram of it. The diagram
was rendered with Mermaid 11.4.1 before it went in, and its first layout,
which drew the switch's lines through the main Wi-Fi router's box, was
redrawn. The port tables, the IoT and work networks' placement
(docs/09-iot.md §6, docs/10-work-devices.md §6), the controller notes, the
standby's port, the re-checks and the console trap follow it. Nothing in the
configuration names these devices, so nothing else changed. The switch's
VLANs are the operator's to set, and until they are, every port on it is on
VLAN 1.

**The pins.** A survey that day, with each directory's `check-tags.sh`,
Renovate's own lookup and `tools/estate.py floors`, found six releases newer
than their pins, three pins rebuilt under their tags, a plugin and two of
Debian's floors. Each was read, moved and run as each directory's records
say. Here, adguardhome-sync v0.10.1 was read from `v0.9.6..v0.10.1` (§5, its
row) and run through `standby-sync.sh` between two AdGuard Home 1.0.0s with
§7ai's harness: a first push, a push after each side restarted, and pushes
to a standby rebuilt from nothing, with and without `FORCE`. Each was a
clean pass that left the standby matching the Pi in every mirrored section,
and the rebuilt standby refused a wrong password. Postgres 18's rebuild
under its tag, gosu 1.20 and its socket directory at `/run/postgresql`, ran
from empty in two seconds. And openssl rose to 3.5.9-1~deb13u1 and sudo to
1.9.16p2-3+deb13u5, the archive's newest on both architectures, by
`floors --write`. Docker's packages, the bouncer, the one Action, ShellCheck
and CI's Compose were current.

**Two blind spots in the tag checks.** Renovate's lookup named two updates
that this directory's `check-tags.sh` had called current. GHCR answers at
most 1,000 tags a page whatever `n` asks, and the check read one page, so a
repository whose signature tags outnumber its releases ended before its
newest: adguardhome-sync's v0.10.x were on its second page. The check now
reads every page, as the VMs' checks already did, and named v0.10.1 where it
had said current. And a held pin skipped the digest check here and on the
media and personal VMs, so Postgres 18's rebuild went unreported. A hold
keeps the version, not the bytes, so each check now reports such a tag as
rebuilt, and all three did for their Postgres pins before the move.

**The two rules.** The estate's AGENTS.md §5 records them: no em dash and no
semicolon in any sentence a person reads, and no link to a chat session
anywhere. Text written before keeps its punctuation until it is next rewritten,
and this round's commits and pages follow both.

**CI on Ubuntu 26.04**, as §7aj ran it. ShellCheck was clean,
`tools/estate.py check` passed every check, and `tests/validate.sh --strict
--pull` exited 0 with no FAIL in all eight runs under Compose 5.8.0. This
directory
had 106 OK with failover off, 119 with it on and 80
with no Proxmox host. The standby had 19, the media VM 17,
the apps and personal VMs 16 and 16, and `renovate/`
13.

Not run: on the Pi, the Zero or the VMs, or on arm64. The switch, its VLANs
and the router, which nothing here can reach.

## 7al. sudo-rs in sudo's place on every host, and Debian 13 decided for the VMs: what was run, 2026-11-23

The request was for sudo to be replaced by sudo-rs on every host, and for a
decision on the system the VMs run. The estate's AGENTS.md §6 records both,
as **Debian 13, trixie, on every host**, with the alternatives weighed, and
**sudo is sudo-rs on every host**. `tools/sudo-rs.sh` makes the switch, and
`tools/host-baseline.sh` runs it before its SSH part and reads it in
`--check`, which now names the system as well.

**Read.** Debian 13's sudo-rs 0.2.5-5+deb13u1 and sudo 1.9.16p2-3+deb13u5,
their files and maintainer scripts, and sudo-rs's source at v0.2.5. sudo-rs
installs beside the original, as `/usr/bin/sudo-rs`, with no PAM file and
no claim on `/usr/bin/sudo`, and reads the original's `/etc/sudoers`, its
includes and its PAM service `sudo`. It has no `sudoedit`, no `--askpass`,
no I/O logging, and no `umask` setting, which came in 0.2.7. As root it
lists another account's grants without a password (`-l -U`), which is the
proof the switch waits for. On Raspberry Pi OS, `rpi-eeprom` depends on
`raspi-utils`, which depends on `raspinfo`, which depends on `sudo`. And
raspberrypi-sys-mods' `010_global-tty` sets `timestamp_type`, which sudo-rs
0.2.5 reports as an unknown setting at every run.

**Found by the runs, and put right before the commit.**
- sudo-rs prints its version on its standard error, so the first switch,
  which read the standard output, judged itself failed and put the original
  back, cleanly.
- dpkg looks a statoverride up by the name the package gives a file, not
  by the diversion's, so an override on `sudo.ws` was ignored, and
  reinstalling the original made it setuid root again. The override is on
  `/usr/bin/sudo` now, and each reinstall since left `sudo.ws` at 0755.
- With `/usr/bin/sudo` given over to sudo-rs, `apt remove sudo-rs` would
  have left no sudo. A package of no files, `selfhost-sudo-rs`, depending
  on both sudos and protected, now makes apt and dpkg refuse to remove
  either. Its first `Depends: sudo` let apt plan to swap the original for
  sudo-ldap, which provides `sudo` with no version, so its dependencies
  carry versions now. A removal that dpkg refused still left the package
  selected for removal, so the next apply selects it for install again.
- Debian 13 gives an account the umask 002, through pam_umask. The
  original runs a command as root with 022 added, so a file it makes is
  644, while sudo-rs 0.2.5 passed 002 through and the same file was 664.
  `/usr/bin/sudo` is therefore a wrapper of two commands, `umask g-w,o-w`
  and an `exec` of sudo-rs, and the switch checks the umask that a command
  gets through it.

**Run.** `tests/sudo-rs.sh`, in `debian:trixie` at `sha256:9c6e381421d0...`
with dpkg 1.22.22 and the archive's packages of the day: 81 checks in 19
cases, every one passed.
- Applied by the operator through the original sudo, and again through
  sudo-rs, which found it as before.
- The operator's sudo: a password on standard input and on a terminal, the
  ticket then taken by `sudo -n`, `SUDO_USER`, `VAR=value`, `-u`, `-i` and
  `-l`, root's `sudo -u` back to the operator, as `restore.sh` runs it,
  and a script by a relative path, as setup's steps call them, run as root
  where it was called. A wrong password and an account outside the group
  `sudo` were refused.
- The umask: 0002 raised to 0022, and 0022 and 0077 kept.
- The original and sudo-rs, each reinstalled under the switch. Removing
  either sudo with `apt-get remove`, purging the guard with `apt-get
  purge`, and `dpkg -r` of each, all refused.
- `--undo` and `--release`, each run through the other sudo.
- Refused before anything changed: a setting sudo-rs does not know, a
  policy that grants the group `sudo` nothing, and someone else's override
  on `/usr/bin/sudo`. A switch that failed part-way, put back whole.
- Raspberry Pi OS's four drop-ins, with a first account granted sudo with
  no password: `010_global-tty` set aside at mode 440, `NOPASSWD` and
  `env_keep` honoured, and the file put back by `--undo`.
- Through `tools/host-baseline.sh`: as before, then a refusal that warns
  and lets the step go on while `--check` fails, then the switch at the
  next run, once the policy was put right.

A copy with one fix undone, `installed()` reading `ii` alone, failed 14
of the 80 checks the test then had, and exited 1, so the test catches what
it covers. And
`tools/estate.py floors` found sudo-rs's floor, 0.2.5-5+deb13u1, the
archive's newest on amd64 and arm64.

**CI on Ubuntu 26.04**, as §7ak ran it. ShellCheck was clean,
`tools/estate.py check` passed every check, and `tests/validate.sh --strict
--pull` exited 0 with no FAIL in all eight runs under Compose 5.8.0. This
directory had 106 OK with failover off, 119 with it on and 80 with no
Proxmox host. The standby had 19, the media VM 17, the apps and personal
VMs 16 each, and `renovate/` 13.

Not run: on a Pi, on Raspberry Pi OS, on a VM under systemd and over SSH,
or on arm64 (docs/gaps.md, item 45).

## 7am. Every pin a seventh time, a check for the pages' typography, and the estate cleaned up: what was run, 2026-11-27

On 2026-11-27, the request was for everything to be updated, and for
everything to be cleaned up and optimised.

**The pins.** A survey that day, with each directory's `check-tags.sh`,
Renovate's own lookup and `tools/estate.py floors`, found nine releases newer
than their pins, six pins rebuilt under their tags, Debian's Chromium for
FlareSolverr, and Docker Engine 29.10.1 and Compose 5.8.1 for every host.
Debian's 24 floors, the bouncer, the one Action and ShellCheck were current.
Each was read, moved and run as each directory's records say. Here:
- **Traefik v3.8.0**, the first of its line, read from its changelog, its
  migration notes and the diff of every file cited here (§5, its row), and
  eleven citations moved to new lines. Run beside v3.7.19 on this tree's
  rendered configuration: the same 45 routers, 39 services and 20
  middlewares, every one enabled, the plugin loaded from the registry, every
  ban, AppSec refusal, forwarded header and path answered alike, SearXNG's
  router still writing no line, and the same error and warning lines.
- **Authentik 2026.8.7**, a security release of eleven advisories, three of
  which reach every deployment (§5, its row). Run from empty with this
  stack's variables: healthy in 157 seconds, the blueprints converged in 242
  and then matched, `--check` naming only `akadmin`'s missing second factor,
  and the outpost check sending all thirty-two hosts to sign in all three
  ways.
- **Squid's rebuild** under `7.2-26.04_edge`, Squid 7.7 as before, beside the
  build it replaces, each parsing the configuration rendered from
  `tests/fixtures/gateway.env`: exit 0 and the same eleven warnings, the four
  ranges the fixture's subnets overlap, `Via` off, and the test container's
  name, which resolves to nothing without a network.
- **Docker Engine 29.10.1**, read from `docker-v29.10.0..docker-v29.10.1`:
  libnetwork's store refusing stale writes, `docker cp` staging its mounts in
  a private directory, BuildKit v0.35.1, and uploads that send `Expect:
  100-continue` fixed. Its `dockerd --validate` passed each host's
  `daemon.json` as that host's `host-prep.sh` merges it from nothing: the
  Pi's, the standby's, the three VMs' and Renovate's.
- **Compose 5.8.1**, read from `v5.8.0..v5.8.1`: one precedence for a
  project's name, `--project-name`, then `COMPOSE_PROJECT_NAME`, then the
  file's `name:`, which every directory here sets and nothing overrides,
  `restart` and `wait` refusing a service the model lacks, and fixes to
  `pre_stop` hooks, which nothing here uses. CI's Compose moved with the
  hosts' by `tools/estate.py sync-compose`.

**A check for the pages' typography.** `tools/estate.py typography`, which
`check` runs, and CI with it, fails an em dash, a semicolon or a spaced dash
in a page's prose or a diagram's labels, outside the records and
docs/history. Code, links, URLs and comments are not prose to it. On a copy
of the tree it caught six faults planted in prose, a table and a diagram's
label, and passed a planted code span, range, URL, shell block and record.
It passes the 68 pages as they stand.

**The scripts' comments and messages.** Every comment and printed message in
the estate's scripts and configuration now follows the rule, as its
pages have since §7ak. A rewriter read each file's comments and the strings
given to a message call, and nothing else, and kept every file's line count,
so a citation by line still holds. It changed 1,384 em dashes and spaced
hyphens standing for dashes, and 1,335 semicolons, in 216 files. A semicolon
list, code that begins a sentence and a word that was code or English by its
place, 57 of them, were rewritten by hand. A second reading, apart from the
first, found every changed line's code byte for byte as it was outside its
strings and comments, and every script still parses. `tests/validate.sh`
counts a note that says something is absent as a skipped check whatever
punctuation follows the word, as it counted a dash before, and matches the
same 31 notes. `tools/estate.py typography` now also fails an em dash in any
file and a semicolon between words in a comment, and caught each fault
planted on a copy while passing shell, quoted code and `;;`.

**Dead code and copies.** No shell or Python function in the tree goes
uncalled once `setup.sh`'s steps and `failover-ctl.sh`'s actions are counted
as their dispatchers name them, every template is rendered, every monitor is
loaded, and no file is a stray. The three VMs' `scripts/proxmox-firewall.sh`
are one file kept three times, and `tools/estate.py parity` now fails the
copies apart. It caught one copy changed on a scratch tree.

**Faster checks.** This directory's `validate.sh` rendered its Compose model
nine times a run, the same model each time, and renders it once now. Timed
in the CI container below, its three runs took 14, 13 and 12 seconds where
they took 16, 15 and 13, with the same checks passing. The rest was measured
and left: the VMs' runs already render each variant once, CI already cancels
a run its pull request has superseded, and the images build only on a merge
into `main`. ShellCheck over every script took 34 seconds, and the apt step
74 through the test environment's proxy.

**Left to the operator.** Five old branches that `dev` holds in full can be
deleted. `main` is 498 commits behind `dev` and none ahead. And the four
repositories the estate came from can be archived once nothing reads them.

**CI on Ubuntu 26.04**, as §7aj ran it, with Compose installed inside the
container from its release and checked against its checksum, as the
workflow installs it. ShellCheck was clean,
`tools/estate.py check` passed every check, and `tests/validate.sh --strict
--pull` exited 0 with no FAIL in all eight runs under Compose 5.8.1. This
directory had 106 OK with failover off, 119 with it on and 80 with no Proxmox
host. The standby had 19, the media VM 17, the apps and personal VMs 16 and
16, and `renovate/` 13.

Not run: on the Pi, the Zero or the VMs, or on arm64.

## 7an. Every pin an eighth time, and the Pi's holds matched again: what was run, 2026-11-29

On 2026-11-29, the request was for everything to be updated.

**The pins.** A survey that day, with each directory's `check-tags.sh`,
`tools/estate.py floors` and a look at the pins neither reads, found six
releases newer than their pins, three pins rebuilt under their tags and
Debian's next Chromium for FlareSolverr. Debian's 33 floors, the bouncer,
`actions/checkout`, ShellCheck and `@actual-app/api` were current. Wallos
5.12.0 and 5.13.0 and SearXNG's build were published that day, so each is
younger than the three days Renovate waits, and moved now as asked. Each was
read, moved and run as each directory's records say. Here:
- **Squid's rock**, rebuilt under `7.2-26.04_edge`: both builds hold the same
  75 packages at the same versions, by chisel's manifest, run Squid 7.7, and
  parse this tree's rendered `gateway.conf` alike, with nothing fatal and the
  same four warnings.
- **The holds in `check-tags.sh`** had matched no pin since every reference
  named its registry. It looked `postgres` and `ubuntu/squid` up where the
  stacks now write `docker.io/library/postgres` and `docker.io/ubuntu/squid`,
  so Postgres 19 was reported as newer and Squid's 26.04 track was guarded by
  nothing. Each hold is keyed now as the stacks write the reference, and a
  hold that matches no pin is reported and counted. Run: `postgres:18-alpine`
  held at its tag, its digest unmoved, and a copy with the old key reported
  the hold as idle.
- **Renovate's lookup** of the whole tree after the moves, at 45.4.0:
  "No config migration necessary", exit 0 after 48 seconds, 86 pins read and
  3 updates proposed, the Postgres 19 majors the estate holds.

## 7ao. The open gaps fixed where they can be here: what was run, 2026-11-30

On 2026-11-30, the request was for every problem to be fixed: the two reported
that day, and each open gap that can be fixed here, in code, without hardware, a
service only the house has, or a decision of the operator's. Each was run as its
directory's records say, on test hosts removed afterwards.

**Reported.** The apps and personal VMs' backups skipped the night the
clocks go forward, their 02:40 and 02:00 not existing then: each timer
runs `backup.sh --nightly` an hour later as well, which does nothing when
that night's archive is there. FlareSolverr's certificate test was run
again on Chromium 156.0.8078.114 (media/docs/records.md).

**Fixed, by directory.** The apps VM: its gaps items 14, 22, 23 and 27
closed and 17 narrowed, and 16 closed after. The personal VM: 23, 24, 26
and 30 closed, and 7, 8 and 19 narrowed, with `make monica-root` new, and
22 and 31 closed after. The media VM: 4, 17, 28 and 29 closed and 44
narrowed, and 25, 40 and 42 closed after. Renovate's VM: 5 closed, its
firewall walked by `tools/nftwalk.py` as the apps VM's is. The walk's
`named_tables` holds each VM firewall file's own text to its table. Here,
items 47 and 48 closed and items 27 and 30 narrowed:
- **Homarr's refusals asked from the Pi** (docs/gaps.md, item 48). `make
  smoke` sends Homarr's MCP registration, a discovery document and a
  request with an `ApiKey` header to `mediahub.${DOMAIN}` at the Pi's own
  address, and fails any answer but 418, naming it. Run on Traefik v3.8.0
  with the routes and middlewares rendered from the fixture, the ACME
  resolver and the CrowdSec plugin left out, which no chain asked uses:
  from an address on the LAN all three were 418, from one outside it 403,
  with `homarr-refused` taken out 500 from forward auth with no Authentik
  behind it, and with no media route 404, each named, and the routes as
  rendered passed again.
- **The estate's Podman settings held** (docs/gaps.md, item 47). In the
  Pi's test host image, Podman 5.4.2 took `log_driver` from a drop-in
  sorting after `50-selfhost.conf` over the estate's, and not from the same
  file sorting before it, nor from a `.bak`. The host step's new check, on
  scratch drop-ins, refused a later one setting `firewall_driver` to
  iptables and a broken one, naming each, passed one repeating the
  estate's value and one setting another key, and refused an account's
  drop-in giving the containers other resolvers.
- **Squid's repeated logs** (docs/gaps.md, item 27). Podman 5.4.2's Quadlet
  generator, run dry over a unit for Squid, writes `podman run ... --replace
  --rm` and a stop that removes the container, so each start of the unit
  begins with empty logs and repeats nothing. Pebble's restart of a failed
  Squid, inside a running container, was not run.
- **The geoblock's list** (item 30). `download.db-ip.com` answered, and
  `dbip-country-lite-2026-11.csv.gz`, 4,623,153 bytes and 732,796 ranges,
  fetched in 0.7 seconds with `geo-allow.sh`'s own curl flags. Its builder,
  as the script holds it, made Australia's set in 0.67 seconds on a 4-vCPU
  x86 test host: 12,277 IPv4 prefixes, 57,061,157 addresses, 207,781 bytes.
  `geo.nft`, rendered with port 51820, and then the set loaded in a scratch
  namespace, the set in 0.06 seconds and again over itself in 0.09:
  8.8.8.8 refused, and 1.1.1.1 and Telstra's 139.130.4.5 admitted.

**Decided and carried out, later that day.** The request then was for the rest
to be fixed where it can be, and for every decision left to the operator to be
taken and carried out. By directory: the apps VM's items 1 and 10 closed by
change and 3 to 6, 15, 20, 21 and 24 by decision. The personal VM's 19 by
change, 15 narrowed by change and closed by decision, and 10, 14, 16 to 18, 20,
21, 25, 29 and 36 by decision. The media VM's 12 by change and 1, 3, 9, 10, 19
to 24, 26 and 41 by decision. The standby's 6, and Renovate's 4 and 6, by
decision. Here, items 34 and 36 closed by change, 14 by change and decision, and
5, 11, 19, 25, 26, 28, 32, 33, 37 and 40 by decision, each with its §5 row:
- **Ghostfolio's token sign-in refused** (personal/docs/gaps.md, item
  19). Traefik v3.8.0 with the routes and middlewares rendered from the
  fixture, as for item 48, under the estate's static `accessLog`
  settings, `addInternals` included, from a LAN address. `POST
  /api/v1/auth/anonymous` answered 418 in four spellings of its case and
  slash, by GET, and through `//`, `/./`, `/x/../`, `%61` and a query,
  while `/`, `/en/home`, `/api/v1/info`, `/api/v1/health`, both OpenID
  routes, `/api/v1/auth/anonymous/x` and `/api/v1/auth/anonymousx`
  reached forward auth, 500 with no Authentik behind it. The refusal was
  logged, `ghostfolio-refused@file` 418. The smoke block's three probes
  passed against it, and failed 500 with the router taken out and 000
  with nothing listening, each named. Read beside it at Ghostfolio
  3.101.0: the controller's one token route is `POST anonymous`, at
  version 1 alone.
- **Actual's and Ghostfolio's routers log nothing** (item 34). Requests to
  both hosts, a made-up token in each sign-in's URL among them, wrote no
  line and no token, while `tools.` and `chef.` were logged.
- **IT-Tools framed by its own origin** (item 36). `tools.${DOMAIN}`
  answered `X-Frame-Options: SAMEORIGIN`, and `chef.`, `wealth.` and
  `budget.` `DENY`. No browser was tried. `make validate` failed five
  broken copies, each naming its fault: the refusal without `(?i)` or the
  trailing slash, the refusal sent to Ghostfolio, Actual's log turned back
  on, the variant's HSTS changed and CyberChef put on the variant.
- **The router's export watched** (item 14). The smoke block over scratch
  directories: none noted, an export 28 days old passed, one 181 days old
  noted, a plaintext file failed beside either, named, and a missing
  directory noted as none.
- **The outpost's `rd`** (apps/docs/gaps.md, item 6). Read at Authentik
  2026.8.7: the outpost sends a visitor with no session to `start?rd=`
  with the URL asked for, its query whole, and carries it again in the
  OAuth state. Vector 0.62.0, the pin, ran the off-box program with `rd`
  added over sample lines: `rd`, `code` and `state` came out `REDACTED`,
  and `ard=` and `q=` whole.

**Left open.** The rest of each directory's gaps need hardware or a
service only the house has, or upstream, as each item says.

## 7ap. Valkey in Redis's place, and the dashboards in liquid glass: what was run, 2026-11-30

On 2026-11-30, the request was for Valkey instead of Redis, and for the
dashboards' look and use reworked in a liquid glass design. Redis was left
in two images, both the media VM's, and each now carries Valkey 9.2.1 in
its place (media/docs/records.md, its record of that day). Authentik has
used none since 2025.10 (§5), and the personal VM's Ghostfolio already
used Valkey.

- **Homepage, the admin dashboard** (§5, the row on liquid glass). Homepage
  v2.8.0, the pin, on the gateway fixture's rendered configuration, with
  stand-ins for what its tiles ask: small HTTP servers at each tool's
  address, Uptime Kuma's status page among them, sample CrowdSec and update
  summaries where the timers write theirs, and Podman's container list,
  health filters and stats on its socket. In Chromium at 1440 by 900 and
  as an iPhone 14, dark and light: every pane glass over the field, rows of
  equal height, statuses and gauges lit, and quick launch a glass sheet over
  a veiled page. With less transparency, more contrast and less motion
  emulated: opaque panes, no backdrop filter, no orbs, firm edges. Two
  findings shaped the file: Homepage paints `html`, `body` and `#__next`
  unlayered after it, so the field moved to the root, and it reads
  `useEqualHeights` only at start, sizing a card to its row less 0.5rem, so
  the card's margin is 0.5rem. `make validate` passed the stylesheet, which
  names no address but the banner and holds no backslash.
- **Homarr, the household's dashboard.** The image built with Valkey, on a
  test board made as `homarr.sh` makes them: its six tiles, the calendar
  and the costs notebook, the banner uploaded and the stylesheet set as the
  custom theme, 13,433 characters with the banner's rule. The same views,
  and Ctrl+K's search. The canvas Homarr zooms gave the scaled lengths a
  declaration of their own inside it, and Homarr's red and orange accents
  became the board's violet and coral.

Not run: on the Pi or the media VM, or in Safari, where `backdrop-filter`
needs its prefix, written beside each.

## 7aq. The status page in liquid glass, declared: what was run, 2026-11-30

Uptime Kuma's status page took the dashboards' liquid glass too, as offered with
§7ap. Its look had been the UI's, Kuma's own greens on white or near black. It
is now the file's (§5, the row on the status page):
`config/templates/uptime-kuma/status-page.css`, in the admin dashboard's palette
and material, and the theme `auto`, both declared beside the monitors and set
and compared by `uptime-kuma.sh` as the title and the monitors are.

- **Read first.** Kuma 2.5.12's page, from the image built here. It renders
  `customCSS` as a text node in a style element after the app's own
  stylesheet (`dist/assets/index-Jx5YQFgc.js`), so nothing in it is read as
  markup. Kuma's rules for the page carry each component's scope attribute
  and the theme's class on body, up to four classes and an attribute, and
  its uptime pills' fills carry `!important`, as Bootstrap's `.bg-*` do,
  with their opacity in `--bs-bg-opacity`. The heartbeat bar is a canvas,
  drawn in colours read from the root's `--bs-primary`, `--bs-danger`,
  `--bs-warning` and `--maintenance` and its own `--beat-empty-color`, at
  each draw and each change of theme. The tooltip over a beat is moved to
  the end of the body. `saveStatusPage` stores `theme` and `customCSS` as
  given, and `addStatusPage` sets `theme` to `auto`.
- **Run.** The image built from `images/uptime-kuma`, on a volume the
  converge filled from empty with the gateway fixture's 45 monitors and the
  page listing them. Small stand-ins answered at every address a monitor
  asks: HTTP servers for the VMs, the DMZ and the gateway's own containers
  by name, HTTPS for Proxmox, and for `auth.home.fixture.test` with a
  certificate from a throwaway authority Kuma was told to trust, answering
  403 as Traefik does, a DNS server for the two DNS monitors, a listener on
  the Renovate VM's SSH port, and each push monitor pushed through Kuma's
  API with its derived token. `--check` reported `the status page gateway
  differs: look`, the converge `updated the status page gateway: look`, and
  `--check` after it was clean. In Chromium at 1440 by 900 and as an iPhone
  14, dark and light: every pane glass over the field, the pills and beats
  in the states' colours, the overall state lit in its own, and the beat's
  tooltip a glass bubble. With one stand-in stopped, the page degraded and
  its monitor went pending, then down. With an incident posted, a pane
  tinted in its style's colour. With less transparency, more contrast and
  less motion emulated: opaque panes, no backdrop filter, no orbs, firm
  edges. No request failed and the console logged no error.
- **Found.** A pill's glow outside its ring was cut square by the row, whose
  name and pill Kuma clips to their line, so a pill keeps its ring and an
  inner glow alone. Kuma gives a group's name the toggle's class, so the
  orchid is the chevron's alone.
- **Refused**, each in a copy of the rendered tree: `url(` in either case,
  `@import`, `image-set(` with a bare string, `-webkit-image-set(`, `src(`,
  a backslash escape spelling `url(`, the theme `sepia`, and a stylesheet
  that is missing, a path, or not a `.css` file. Passed: a comment naming
  `url(`, the theme `dark`, and neither a stylesheet nor a theme, which
  holds Kuma's own look. `tests/validate.sh --strict` passed every
  directory's checks, its notes those that need the hosts themselves.

Not run: on the Pi, or in Safari, where `backdrop-filter` needs its prefix,
written beside each.

## 7ar. The status page's logo, the household's mark: what was run, 2026-11-30

The household's mark was approved as the status page's logo, which
had been Kuma's own. It is the file's now (§5, the row on the status page):
`config/static/uptime-kuma/purplecoral-icon.png`, named by `status_page`'s
`logo`, which `uptime-kuma.sh` sends and holds.

- **Made.** The estate's one image of the mark is the banner,
  `purplecoral-header.jpg`, where it stands at x 474 to 719 and y 142 to 368
  on a navy field of (25, 29, 40), with faint grid lines and glows. Cut out
  of that field, the branches' crossings, which the banner draws in its
  navy, read grey on a light page, so the mark was set back on the navy
  instead. Each pixel's share of the mark was measured against the field
  read around it, glow and grid included, and against the nearest branch's
  own colour, then drawn on flat #191d28, 184 pixels wide in a square of 256
  with corners of 58: 35,099 bytes, legible at 16 pixels.
- **Read first.** Kuma 2.5.12's `saveStatusPage` takes a logo as a PNG's data
  address alone, writes it to `/upload/logo<id>.png`, and names it with the
  time it was saved after it. Kuma serves `/upload` itself
  (`server/server.js`). Its socket.io sets no message limit of its own, so
  engine.io's 1,000,000 bytes holds (`engine.io/build/server.js`).
- **Run.** The image built from `images/uptime-kuma`, on an empty volume, with
  §7aq's stand-ins. The converge added the page and updated it for
  `monitors, look, logo`, and `--check` after it was clean. The file Kuma
  served had the declared file's SHA-256, the page Kuma rendered named it as
  the tab's icon, and the page's own script drew the tab's icon from it. A
  red PNG saved at the same path, as the UI would, was reported by
  `--check` as `logo` and put back by the converge. With no logo declared,
  the converge restored Kuma's own, `/icon.svg`, and with it declared again
  sent it again. In Chromium at 1440 by 900 and as an iPhone 14, dark and
  light: the logo loaded, 52 pixels square, every monitor up and no error.
- **Refused**, each in a copy: a logo that is missing, a path, not named
  `.png`, not a PNG, or over 262,144 bytes. Passed: no logo declared.
  `tests/validate.sh --strict` passed every directory's checks, its notes
  those that need the hosts themselves.

Not run: on the Pi, or in Safari.

## 7as. Passkeys, qui's sign-in and qBittorrent's frontend: what was run, 2026-12-01

The request was for qui configured automatically and made qBittorrent's
default frontend, for Authentik to be checked as set up automatically and
integrated with services such as Jellyfin, and whether Authentik could have
passkey support. qbit.<domain> now serves qui, failing over to qBittorrent's
own page, qui signs in through an OpenID client of its own, and the sign-in
page takes passkeys (§5, the rows on each).

- **Authentik, from the blueprints at HEAD to these, as an installed Pi takes
  them.** The pinned server, worker and Postgres, named as the stack names
  them, with the fixture's `.env`, on a test host's Docker. The worker applied
  HEAD's three blueprints itself. `authentik-blueprints.sh --check`, through a
  `podman` and a `systemctl` standing in for the units, then named the old
  state against the new files: qui's forward-auth provider still held and
  still served by the outpost, no qui OpenID provider, and a sign-in page
  taking no passkey. The converge applied `require-mfa.yaml` and `access.yaml`
  on its third try, a worker task having held the same rows twice, and then
  matched, but for akadmin's missing device, which its first login enrols. An
  earlier try was refused whole: Authentik validates an entry whole, and the
  identification stage's, without `user_fields`, read as matching no field,
  "When no user fields are selected, at least one source must be selected".
  The file states upstream's two now.
- **Read back.** qui's proxy provider gone, and from the outpost's 31. Its
  OpenID client confidential, the authorization code grant alone, one strict
  return to `https://qbit.<domain>/api/auth/oidc/callback`, openid and
  profile, its application hidden and bound to gateway-admins. The
  identification stage taking passkeys through `gateway-passkey-sign-in`,
  WebAuthn alone, user verification required, and no passwordless flow.
- **Passkeys, through the flow executor as a browser on auth.<domain> drives
  it**, by a software authenticator of a P-256 key: an administrator and a
  household member each signed in by password, were stopped at the
  second-factor stage, chose WebAuthn and registered a passkey, the stage
  asking a resident key and user verification as preferred. From a new
  browser each then signed in from the identification stage by the passkey
  alone: refused without user verification, "Assertion failed", and signed in
  with it, asked for no password and no second factor. A counter that did not
  rise was refused as well.
- **Planted, each named by `--check` and put back by the converge:** the
  passkey stage's user verification preferred, a passwordless flow linked
  from the page, and the page's passkeys taken through the second-factor
  stage, which also takes TOTP and recovery codes and asks verification as
  preferred.
- **qui's sign-in, end to end**, qui v1.37.0 given the stack's settings with
  the test host's issuer address: qui handed out Authentik's authorisation
  address for client qui, PKCE S256, scopes openid, profile and email,
  returning to qbit.<domain>. The administrator, signed in by passkey, came
  straight back with a code, implicit consent asking nothing, and qui took
  it, exchanged it and opened a session as admin1, by oidc. The member was
  shown Authentik's page and given no code: its policy engine admits admin1
  to qui's application and not member1.
- **qbit.<domain>'s failover, on Traefik v3.8.0**: the rendered template's
  three services, their servers pointed at the test host's qui and
  qBittorrent, answered with qui's page while qui ran, qBittorrent's own 3
  seconds after qui stopped, and qui's again 5 seconds after it started.
  qui's Host allowlist ignores the port and holds for /health as well, so the
  health check from the Pi passes on `VM_MEDIA_HOST` being on it.
- **`validate.sh`**, four faults planted in a copy, each failed by name: the
  media VM's qui secret not this `.env`'s, qui returning to qui.<domain>, the
  route's health check at /api/health, and qbit.<domain>'s router watched by
  no monitor. Every directory's checks then passed.

Not run: a browser's own passkey autofill, on the Pi, or through the
gateway's TLS and forward auth.

## 7at. Passkeys offered, AdGuard set up and styled, and the job's name kept: what was run, 2026-12-01

The question was whether passkeys could be offered by default without anyone
opening their settings, for AdGuard to be set up automatically with more
reputable lists and styled with CSS if possible, and for Actual to be set up
automatically. Passkeys are now offered at enrolment and after a sign-in by
password and code, `make reload` completes AdGuard's wizard and holds its
settings, AdGuard wears the household's liquid glass, and access.yaml keeps
the name the personal VM's household job holds in Actual (§5, the rows on
each).

- **Passkeys offered, on 2026.8.7**, the pinned server, worker and Postgres
  with the fixture's `.env` on a test host's Docker, driven through the flow
  executor as a browser drives it, with a software authenticator. A first
  draft renamed upstream's own setup stages, and on a first start upstream's
  blueprints, applied after the gateway's in whatever order discovery queued
  them, put back "TOTP Device" once and "WebAuthn device" once after the
  converge had matched. The gateway now names stages of its own,
  `gateway-passkey-setup` ("Passkey", a resident key and user verification
  required) and `gateway-app-setup` ("Authenticator app"), leaving
  upstream's to each user's settings. The offer's first policies read the
  prompt's answer flat, where the plan keeps it under `attributes`, and
  never passed. Read and fixed. Nineteen expectations then held: enrolment
  offered Passkey and Authenticator app; an app chosen, the offer followed,
  with now, next time and never; next time kept, and asked again; now asked
  a resident key and user verification as required; no offer once a passkey
  existed; a passkey alone signed in, asked no password, code or offer; a
  passkey chosen at enrolment, and no offer after; never kept, and not asked
  again.
- **From the committed blueprints**, as an installed Pi takes them: the new
  `--check` named ten differences, the two setup stages, the second-factor
  stage's choices, three offer stages and their policies. The converge
  applied `require-mfa.yaml`, and the check then matched, but for akadmin's
  missing device. A policy's code changed was named, and the worker's own
  file watcher applied it before the converge did. Four faults planted, each
  named and put back: the first offer stage's policy binding deleted, the
  third judged when the plan is made, the app's setup stage renamed, and the
  passkey's user verification preferred.
- **AdGuard, v1.0.0**, fresh on a test host's Docker: `adguard-setup.sh
  --check` failed it with its wizard open. The converge completed the
  wizard, set the upstream, the rate limit and the rewrite, and turned
  filtering and rewrites on. A second run and `--check` found nothing to do.
  Its install routes then answered 403 (`preInstallHandler`, read). Six
  faults planted through its API, each named and put back: the upstream, the
  rate limit, optimistic caching on, filtering off, rewrites off and a second
  `*.<domain>` rewrite.
- **AdGuard's look.** v1.0.0's interface names its classes anew at each
  build and sets 224 design tokens, its dark theme `data-theme` on `<html>`.
  The theme sets tokens and the page alone. Traefik v3.8.0 sent
  `/main.<hash>.css` and `/login.<hash>.css` to `gw-adguard-theme`, whose
  file imports AdGuard's own from the same address with `?original`: themed
  at a held name, AdGuard's own at a name the theme lacked, AdGuard's own
  with the theme stopped (the first request after the dial timed out, the
  rest at once by the health check), and themed again after a restart. A
  first design rewrote the path to a fixed file, and with the theme down
  AdGuard answered 401 for the rewritten path: replaced. `/control/install/*`
  answered 418. Rendered in Chromium, light and dark: the dashboard, the
  sign-in page, the blocklists and the rewrites, every request answered.
  `adguard-setup.sh` wrote the theme under both names, and `--check` named an
  old release's name and an edited copy, which the converge put back.
- **The lists, measured.** The nine before held 1,356,184 domains between
  them. Each of the nine added, with the domains it brought beyond those:
  Phishing Army 70,650, HaGeZi's Pop-Up Ads 8,983, ShadowWhisperer's Malware
  6,259, Dandelion Sprout's Anti-Malware 4,582, URLHaus 981, HaGeZi's Badware
  Hoster 546, the Stalkerware Indicators 284, NoCoin 149 and DurableNapkin's
  scam list 72. HaGeZi's Multi PRO would bring 34,094 more, weighed and left
  out (filters.tsv). Loaded into the pinned AdGuard as local files: empty,
  19.7 MiB, the nine before, 1,596,721 rules and 302.6 MiB, all eighteen,
  1,863,123 rules and 380.9 MiB. Each new list loaded.
- **The household job's name, actual-bot, kept**, on the same Authentik from
  the committed blueprints: the new `--check` named it held by no
  deactivated account, and the converge applied `access.yaml`, on its second
  try, a worker task having held the same rows. The account then stood
  deactivated, in no group and with no usable password, and a second account
  under the name was refused by the database. The invitation flow's
  username prompt refuses a name held (`username_field_validator`, read).
  Planted: the account activated, named by `--check`, and deactivated by the
  converge.
- **`validate.sh`**, every directory's checks, as §7as ran them: the
  second-factor check read only `!Find` and now reads `!KeyOf` as well, and
  the two new routers wanted monitors and the theme server a Homepage tile.
  Each fixed, and every check passed.

Not run: a browser's own passkey prompt, AdGuard on the Pi with its DNS
answering clients, the lists' effect on a household's browsing, and the
blueprints on the Pi itself.

## 7au. Post-quantum WireGuard and TLS, and the media VM's new routes: what was run, 2026-12-01

The request was for a review of WireGuard's security and for quantum
security added to it, with preshared keys among the means. wg-easy 15.5.0
already gives each peer a key of its own, and the gateway's TLS already
agrees a post-quantum exchange, so the work was to prove both and keep them
(§5, the rows on each). The media VM gained SABnzbd and slskd, routed here.

- **wg-easy's preshared keys, read from its 15.5.0 bundle**: a new peer's key
  comes from `wg genpsk` (`ClientService.create`), and both the server's peer
  and the client's configuration carry it as `PresharedKey`
  (`generateServerPeer`, `generateClientConfig`). The database's column is
  `NOT NULL`. A key mixed into the Noise IKpsk2 handshake keeps a recorded
  tunnel unreadable once Curve25519 falls, while the key stays secret.
- **`wg-easy-config.sh --check`'s new lines, on a database built from 15.5.0's
  own ten migrations**: five peers planted, two sharing a key, one with none
  and one with a string that is no key, and `wg show wg0 preshared-keys`
  stood in for by a peer with no key and one wg-easy does not list. Each was
  named, and the check exited 3, admin's TOTP being on. A database of the
  good peer alone was CLEAN. wg-easy's interface was not run: this sandbox
  has no WireGuard module for it.
- **Traefik 3.8.0's key exchange, on its pin with `tls.yaml.tmpl`'s options
  and a test certificate**, asked from Node 24.22.3 with OpenSSL 3.5.9, in
  the pinned Homarr's image: X25519MLKEM768 offered alone was agreed, X25519
  alone was agreed, SecP256r1MLKEM768 alone was agreed, both of the first
  two offered gave X25519MLKEM768, and Node's own default list was agreed
  X25519MLKEM768. Traefik 3.8.0 is built with Go 1.27.4, whose default
  leads with the hybrid. With `curvePreferences` set to X25519MLKEM768 and
  X25519, Traefik took both names and refused SecP256r1MLKEM768, so a list
  narrows what the default already offers. `validate.sh` now fails a list
  that does not lead with the hybrid, and a cap below TLS 1.3, and a planted
  list of X25519 and CurveP256 failed it. `make smoke` asks the live Traefik
  for the hybrid alone, with Debian 13's OpenSSL 3.5. Not run: that smoke
  check, on the Pi.
- **The media VM's routes**: `sabnzbd.${DOMAIN}` to 8085 and `slskd.${DOMAIN}`
  to 5030, each on `chain-admin` with a forward-auth provider bound to
  `gateway-admins`, and each watched by Uptime Kuma at the path its
  healthcheck asks, SABnzbd's with its query, `mode=version`, which the
  monitors' comparison now keeps. `make validate` failed the route to 8085
  once the VM stopped publishing it. Not run: the routes through Authentik.

## 7av. Inbox Zero's route: what was run, 2026-12-01

The request was for Inbox Zero, which runs on the personal VM under the
profile `inbox` (personal/docs/records.md has its runs). Here it gained a
route, `inbox-zero` at `inbox.${DOMAIN}` on `chain-personal`, a
forward-auth application, `Inbox Zero`, bound to `personal` and on the
embedded outpost, a monitor under the profile, and `inbox-zero-refused` in
front of the routes only its relay calls (§5, the rows on each).

- **`make validate --strict` in the Podman test host**: 111 checks, the 19
  units read by Quadlet's generator, and the routers read for each of the
  15 spellings in its new check: the eight the relay alone calls refused on
  `noop@internal`, and Inbox Zero's pages, health and sign-in callbacks
  reaching its router. The sibling parity matched the route's 8484 with the
  port the VM publishes, and its health path with the VM's healthcheck.
- **Nine faults planted in a copy of the repository**, each named: the
  refusal gone, ranked below the route, or without the scheduled paths, the
  access log on, the monitor gone, another port than the VM publishes,
  another chain than `chain-personal`, the binding to `personal` gone, and
  the provider off the outpost.
- Not run: the route and its refusal through a running Traefik, and the
  smoke check's four probes, which ask that Traefik.

## 7aw. CrowdSec kept automatically, and Inbox Zero's switched-off features: what was run, 2026-12-02

The request was for CrowdSec's setup to be checked and then configured, set up
and integrated automatically, and for the Inbox Zero features the household does
not use to be off. Here that is `scripts/crowdsec-setup.sh`, the install's
`crowdsec` step, `gateway-crowdsec-hub.timer`, `make crowdsec` and `make
crowdsec-enrol`, bans told to `ALERT_URL`, and `inbox-zero-refused` widened (§5,
the rows on each).

- **CrowdSec v1.8.2, the pinned image, against a stand-in Central API.** It ran
  under Docker with this estate's acquisition, whitelist and environment, the
  hub from `cdn-hub.crowdsec.net`, and `api.crowdsec.net` pointed at a TLS
  stand-in on loopback, so nothing reached CrowdSec's service. The script ran
  through a `podman` that called Docker:
  - The allowlist: from a list holding an address added by hand, `--check` named
    what it lacked and what it held besides, the converge added and removed
    exactly those, and `--check` then passed. `CROWDSEC_ALLOWLIST` holding
    `0.0.0.0/0`, or a word, stopped the run before anything changed, a console
    option it would have turned off still on. `cscli decisions add` for a LAN
    address was refused as allowlisted, and AppSec answered 200 for a LAN
    source's `/.env` and 403 for a DMZ host's.
  - Context and `manual`: each turned on by hand was named by `--check` and
    turned off by the converge, with a reload of six seconds and no restart.
  - The Central API: with the credentials emptied, as a first start without
    egress leaves them, CrowdSec restarted and ran with the Central API off,
    calling the stand-in for nothing. `--check` named it, and the converge
    registered and reloaded, after which the LAPI logged in, pulled the stream
    and sent its metrics. With the stand-in answering 503 the converge warned
    and exited 0, and the `--hub` run exited 1.
  - Enrolment: `--enrol pi-test` gave the stand-in's link, its request carrying
    the name, three tags and `autoenroll`, and no key. The stand-in accepted 30
    s later, the script saw it within its 20 s poll, reloaded and printed the
    instance enrolled. That first run left `manual` on, which is why the script
    now enrols with it off and keeps it off.
  - The hub: installed from the hub as it was at commit `eb15aaf` (2026-10-05,
    200 AppSec rules in band) through a hub override, then started as a Pi would
    be, without it. `--hub` moved 43 items, 18 of them new virtual patches, and
    `appsec-virtual-patching` from 16.2 to 17.3, in 12 s, the LAPI answering
    throughout, after which AppSec loaded 218 rules in band, with no restart. At
    first every run reloaded, the LAPI's own `crowdsec.db` counting as a data
    file that moved. Left out, a run with nothing to move reloads nothing.
  - Bans told: a DMZ address asking for 14 missing paths in the Traefik log
    earned a four-hour ban, and the summary job sent one message to a local
    receiver, titled "gateway: CrowdSec banned 1 source", saying "A DMZ host,
    banned for 4h by http-probing.", with no address in it. The next run sent
    nothing. With the receiver unreachable the run failed and kept the alert,
    and the run after sent it.
- **Inbox Zero's refusals through a running Traefik v3.8.0**, which §7av left
  unrun: the 28 paths of the features turned off and of the relay refused with
  418, spelled with `//`, `/./`, `/x/../`, `%63` and in upper case as well, and
  the admitted paths reaching the app behind it.
- **`make validate --strict` in the Podman test host**: 112 checks for the
  gateway, 124 with failover and 85 with no Proxmox host, the new step, timer
  and push monitor among them, and every other host's passing too.
  `CROWDSEC_ALLOWLIST` with a range in `DMZ_SUBNET`, and one with host bits set,
  was refused, each named.
- Not run: the step and the timer under the Pi's systemd, a real console's
  enrolment, and the Central API itself, which this test environment's network
  did not reach.

## 7ax. Nametag's route, client and monitor: what was run, 2026-12-02

The request was for Nametag, which runs on the personal VM under the profile
`circle` (personal/docs/records.md has its runs). Here it gained a route,
`nametag` at `circle.${DOMAIN}` on `chain-personal`, `nametag-refused` in front
of the paths its timer calls and the sign-ins it does not use, the OpenID client
`nametag`, declared only while `.env` holds `NAMETAG_OIDC_CLIENT_SECRET`, a
monitor under the profile, and `make nametag` (§5, the rows on each).

- **The client's conditions, judged as Authentik 2026.8.7 judges them.**
  `authentik-blueprints.sh --expected` declared the provider, its application
  and the binding to `personal` with the fixture's secret, and listed all three
  as unapplied with it emptied, the estate's seven other clients the same either
  way. Two faults planted in a copy were each named, and nothing was declared:
  the application without the conditions, whose `!KeyOf` to a skipped provider
  makes Authentik refuse the whole file, and the binding's condition reading a
  misspelt variable that the worker is not given.
- **The drift an emptied secret leaves.** The state declared with the secret,
  given to `compare()` as Authentik's, was compared with an `.env` without it.
  The report held one line more than with the secret: "Authentik holds the
  OpenID provider Nametag, which access.yaml applies only while .env holds
  NAMETAG_OIDC_CLIENT_SECRET, and this .env does not", with what to do. That is
  the line `--check`, and so `make smoke`, prints.
- **`make nametag` on a copy of the fixture's `.env`**, with `setup.sh` stubbed:
  without a secret it made one of 64 hex digits, added `circle` to
  `PERSONAL_PROFILES` and reloaded, the file kept at mode 600 and no temporary
  file left beside it. Run again, it changed nothing. With the example's
  placeholder in place it made one. `OFF=1` took `circle` out and kept the
  secret, and run again it said so.
- **`make validate`**: with `circle` named and no secret it failed, naming
  `make nametag`, and with neither it noted the empty secret. Its checks of the
  personal VM's files matched the route's 8585 with the port the VM publishes,
  its health path with the VM's healthcheck, and the client's ID, issuer and
  return path with what Nametag is given.
- **`nametag-refused` through a running Traefik v3.8.0**: 21 of 21 refused
  spellings answered 418, the timer's calls, the billing and developer routes,
  the native sign-in and the password routes, spelled with `//`, `/./`,
  `/x/../`, `%63`, `%72`, a trailing slash, in upper case and with a query as
  well. 16 of 16 admitted paths reached a stand-in behind it,
  `/api/auth/registered-devices` and `/api/cronjobs` among them.
- **`make validate --strict` in the Podman test host**: 112 checks for the
  gateway and 85 with no Proxmox host, and the personal VM's 19, each passing.
- Not run: an apply to Authentik (gaps item 35), so its own judgement of the
  conditions was read in its source and not seen, the monitor in a running
  Uptime Kuma, and `make smoke` on the Pi.

## 7ay. SSH hardened on every host, and set up where there is none: what was run, 2026-12-02

The request was for SSH secured and set up automatically.
`tools/host-baseline.sh` now installs the server where there is none and holds
every host to the policy in the estate's AGENTS.md, section 6 (the row on SSH
hardened on every host). `tests/ssh.sh` runs it in a Debian 13 container,
`debian:trixie` at its pinned digest, with `openssh-server` and
`openssh-client` 1:10.0p1-7+deb13u4 from Debian's archive that day. That
container has no systemd, so a stand-in `systemctl` started sshd and reloaded
it as Debian's unit does, `sshd -t` and then a HUP, and each login came from an
address of 127.0.0.0/8 of its own, as sshd holds a refused one against its
source.

- **A host with no SSH server.** The step installed `openssh-server`, and a
  dpkg hook found the policy in place when apt handed dpkg the package.
  Debian's package made the Ed25519 host key alone, the one the policy names,
  and no RSA or ECDSA key. The server started on the policy. `--check` passed
  the policy and failed the host as one nobody could log in to.
- **Keys from `ADMIN_SSH_KEYS`.** RSA of 2048 bits was refused with its size
  named, and a line `ssh-keygen` could not read was refused as such, each with
  nothing added. Ed25519, ECDSA and RSA of 3072 bits, the last with spaces
  around it, were added at 600 and owned by `owner`, and on a second run none
  twice.
- **Logins admitted**: `owner` by each of the three keys, over
  `mlkem768x25519-sha256` with AES-GCM, and over
  `sntrup761x25519-sha512@openssh.com`, as OpenSSH 9.0 to 9.8 offer it. The
  log named each login's key.
- **Logins refused**: X25519 alone, as a client before OpenSSH 9.0 offers it
  (`no matching key exchange method found`), ChaCha20-Poly1305 and AES-CTR
  (`no matching cipher found`), an ECDSA host key (`no matching host key type
  found`), a password (`Permission denied (publickey)`), RSA of 2048 bits
  though in `authorized_keys`, a key in `authorized_keys2`, root with a key,
  and an account in neither group, which the log named for `AllowGroups`. Put
  in `ssh-users`, that account logged in.
- **Forwarding**: `ssh -J` and `ssh -L` worked, `ssh -R` was refused, and
  `ssh -A` left no agent on the far side.
- **Host keys**: Ed25519 alone was offered. An RSA host key of 3072 bits, as
  an older host holds one, went into the policy and was offered, ECDSA never.
  Swapped for one of 2048 bits, it was left out and not offered, and `--check`
  noted it.
- **A forced command**, `restrict,command=` as `renovate-status` holds it, ran
  its command alone, and a key behind one counted as no login key.
- **`--check` against an earlier file**: `KexAlgorithms` and
  `PasswordAuthentication` set in a `0-local.conf`, read before the policy,
  failed it, naming both with their values and the `grep` that finds them.
- **`sshd -t` refusing**: with an unknown keyword planted beside the policy,
  the step exited 1 and put the earlier policy back.
- **No key the policy takes**: with no policy and no key, the step left
  password logins on and wrote nothing, and `--check` failed, saying why. With
  the earlier three-line policy and an RSA key of 2048 bits alone, it kept that
  policy, saying why. With an Ed25519 key back, it wrote the new one.
- **A key pasted on a terminal**, through `expect`: a line that is no key and
  an RSA key of 2048 bits were refused, each saying why, and an Ed25519 key was
  added to the `authorized_keys` of `owner`, never to `.env`. A login by it
  worked.
- **From an SSH session, through sudo, on a terminal**, from the earlier
  three-line policy: answered `n`, the step exited 1 with the earlier policy
  back. Hung up at the question, the earlier policy was back within the wait.
  With a fresh login from another address and then `y`, the new policy stayed
  and `--check` passed it.
- **`--keys`**, as an account that cannot sudo, printed `known_hosts` lines for
  Ed25519 and RSA, and a client holding the host to them alone logged in.
- **Stopped, then masked**: stopped, `--check` failed and the step started it
  again. Masked, the step left it off, saying so, and `--check` noted it and
  did not fail.
- 102 of 102 checks held, in 47 seconds. `tests/sudo-rs.sh`, whose last
  section runs the baseline, held 81 of 81, the step now installing the server
  there too.
- **Under systemd 257**, in the Podman test host's image, with no network: a
  running host on the earlier three-line policy took the new one from an SSH
  session through sudo, answered `n` and put back with `ssh.service` reloaded,
  not restarted, hung up and put back, then kept after a fresh login and `y`,
  `sshd -T` and a login over ML-KEM agreeing. The same host with
  `openssh-server` purged and its host keys gone took it again through apt,
  from Debian's package of the same build: the policy was in place before dpkg
  unpacked it, `ssh.service` came up active and enabled with the Ed25519 host
  key alone, and the key from `.env` logged in. 22 of 22 held.
- **A probe beside them**, in the same image with the policy in place: three
  wrong keys before the right one ended the connection with `Too many
  authentication failures`, and sshd logged an RSA key of 2048 bits as
  `refusing RSA key: Invalid key length`, the lines docs/failure-modes.md
  quotes.
- **`tools/migrate.sh`'s key check** in the same image, on one-line
  `authorized_keys` files: Ed25519, ECDSA and RSA of 3072 bits taken, with or
  without a `from=` option, and RSA of 2048 bits, a forced command and a
  commented line refused.
- Not run: a Pi's Raspberry Pi OS, whose `openssh-server` is Debian's build, a
  boot with the server newly enabled, and a client older than OpenSSH 9.0 or a
  PuTTY, whose refusal was shown by offering their key exchange from OpenSSH
  10.0.

## 7az. Podman and its dependencies at Debian 13's newest: what was run, 2026-12-02

The request was for the latest Podman and its dependencies, and chose Debian
13's newest builds, held there, over Podman 6 from upstream (the estate's
AGENTS.md, section 6, the row on Podman from Debian 13).

- **The floors against the archive.** `tools/estate.py floors` read trixie,
  trixie-updates and trixie-security on amd64 and arm64: every one of the 33
  floors stood at the newest build already. Debian's podman,
  5.4.2+ds1-2+b2, depends on six packages that had none:
  `golang-github-containers-common` 0.62.2+ds1-2 and, through it,
  `golang-github-containers-image` 5.34.2-1, `libgpgme11t64`
  1.24.2-3+deb13u1, a security update, `libseccomp2` 2.6.0-2,
  `libsqlite3-0` 3.46.1-7+deb13u2 and `libsubid5` 1:4.17.4-2+deb13u1. With
  floors at those builds, all 39 stood at the archive's newest on both
  architectures, and `tools/estate.py packages` now requires the six of
  every host.
- **trixie-backports**, read the same day, carries passt
  0.0~git20260728.f8df3f1-1~bpo13+1 and nothing else of Podman's, outside
  the security suite. Not taken.
- **What Podman runs**, as `podman info` names it in the Podman test host's
  image: crun from `crun_1.21-1`, conmon from `conmon_2.1.12-4`, netavark
  from `netavark_1.14.0-2`, aardvark-dns from `aardvark-dns_1.14.0-3`, and
  rootless, pasta from passt's build of 2025-05-03, with containers-common's
  seccomp profile. A binary no package installed, it names `Unknown`.
- **The new check, rootful**, `tools/host-packages.sh gateway --check` as
  root in the gateway's image. crun and conmon copied to `/usr/local/bin`
  and named in a drop-in, netavark and aardvark-dns copied to
  `/usr/local/lib/podman` and named by `helper_binaries_dir`, a copy of
  podman in `/usr/local/bin`, `seccomp_profile = "unconfined"` and a profile
  of no package: each failed, naming the path, and no OK line stood beside a
  failure. `runtime = "runc"`, with no runc installed, failed with Podman's
  own error. With the drop-in gone, netavark left in `/usr/local/lib/podman`
  still failed, as Podman's own search finds it there before
  `/usr/lib/podman`. Put right, the OK line came back. Run as an account
  other than root, it asked nothing of Podman. 16 of 16 held.
- **Rootless**, in the personal VM's image, as the account `.env`'s `PUID`
  names: the OK line named passt too, slirp4netns set as the account's
  rootless network failed, and a `PUID` no account holds failed, saying so.
  4 of 4 held.
- **The packages step**, offline in the same image with every floor met,
  installed nothing and left the libraries marked as installed
  automatically.
- Not run: a real host's `make smoke`, and a host under one of the new
  floors, whose check is the one every floor has had since 2026-11-06.

## 7ba. Five pins moved, and Uptime Kuma's long waits: what was run, 2026-12-02

The request was to update everything. Five of the gateway's pins had a newer
release: Dozzle v11.6.0, the hub here and the media VM's agent with it,
Vector 0.63.0, Uptime Kuma 2.5.13, built here, adguardhome-sync v0.10.2, and
a rebuild of Squid's 26.04 rock. Each was read in its notes and source, its
citations moved, and run in the Podman test host: Debian 13 and rootful
Podman 5.4.2 under systemd, the LAN's addresses on its loopback, and, since
its cgroup has no pids controller, a test-only drop-in of `pids_limit = 0`
in place of each service's limit (§5, the rows on each).

- **Dozzle v11.6.0 beside v11.5.0**, the hub on this stack's networks with
  the mounted `dozzle.yml`, and the agent on the media VM's definition with
  the pair, each behind its own socket proxy. At both releases the two were
  healthy, the agent connected, the setup window stayed shut, every setup
  route refused a JSON request with 403, both hosts listed and read a
  container, and neither logged a warning or an error. New at v11.6.0: a
  form posted to `agent-cert` or `restart` is refused with 415, where v11.5.0
  answered 403 (`requireJSON`). A container removed drops from both hosts'
  lists, where v11.5.0 kept it as exited and asked each proxy for it once
  more, answered 404. Hub and agent each write an install ID of 37 bytes to
  their tmpfs `/data`, which goes to Dozzle Cloud alone and only once a key
  links it (`internal/cloud/install_id.go` and `client.go`). Without the
  mounted `dozzle.yml`, v11.6.0 opened the window and recorded its start in
  a `dozzle.yml` of its own, kept across a restart, where v11.5.0 wrote
  nothing: at both, the mount is what keeps the window shut. Read, not run:
  the agent refuses the new `ScaleService` while actions are off
  (`internal/container/agent/server.go`). The proxies saw the same calls at
  both releases, `/system/df` refused.
- **Vector 0.63.0**, on this tree's rendering of `vector.yaml` and, with a
  test `LOG_REMOTE_URL`, `remote.yaml`, behind the socket proxy as
  `core.yaml` runs it: `vector validate` passed at both releases, and 0.62.0,
  0.63.0, 0.62.0 and 0.63.0 took over the access log's checkpoint in turn
  while it grew five lines a second. Of 250 lines none was missing and none
  archived twice, the key kept in all 250 here and blanked in all 250 sent
  off-box. A line written twice a second apart was archived twice, and a
  container's lines written while no Vector ran were not archived, the limit
  §5 records for `docker_logs`. Neither release logged a warning.
- **adguardhome-sync v0.10.2 beside v0.10.1**, between two AdGuard Home
  1.0.0s, the standby's on its own certificate, each push judged by
  `standby-sync.sh`'s own log check and compare: v0.10.1 sent the blocked
  services' schedule on each of three passes over a standby already matching,
  and v0.10.2 sent nothing over the same two. To a standby rebuilt from
  nothing it sent all five settings the Pi holds, then nothing again. Each
  pass was clean and left the standby matching the Pi, and a wrong standby
  password failed the log check.
- **Squid**, the tag's build of 2026-12-01 against the pin's, by their chisel
  manifests: 75 packages each, Squid 7.7 in both, and four Ubuntu security
  updates, to libdbi-perl, libsasl2-2, libsasl2-modules-db and libsqlite3-0.
  `squid -k parse` read the rendered `gateway.conf` in each, exit 0 and the
  same 110 lines.
- **Uptime Kuma 2.5.13**, built here as `images/uptime-kuma` builds it, its
  page's script now `index-BaiO5Z1x.js` and the build's checks passing, run
  with the arguments `tools/quadlet.py` gives the service: 2.5.12 converged
  from empty, the fixture's 50 monitors in 8 groups, Nametag's among them,
  and the page, then 2.5.13 over its volume, where `--check` was clean and
  the converge changed nothing. A monitor renamed with its interval doubled
  and another deleted, through the UI's own events, were named by `--check`
  (exit 1) and put back, after which `--check` and a second converge changed
  nothing. `--push gateway-backup` exited 0 and its newest beat read up,
  `OK`, a push for a job nothing declares exited 1, and `heartbeat.sh`'s read
  of the newest row worked. The page served its script without jsDelivr,
  plain, gzipped and in brotli, and the flag font itself. From an empty
  volume 2.5.13 converged and checked clean, the volume taken over by uid
  1000. 56 migrations at both, and no error or warning logged.
- **Found: Kuma waits past 24.8 days.** Reading `server/model/monitor.js`
  for its moved lines showed that its `setTimeout` is `unlimited-timeout`'s,
  as it has been since 2.5.0 (#7607), and not Node's, which fires at once
  past 2,147,483,647 ms. In 2.5.13's image, Node's timer fired at once at
  that length and Kuma's had not after three seconds. In a running Kuma, a
  push monitor of 2,150,000 seconds logged no beat in 82 seconds while one of
  60 seconds went down on time. So the reason given on 2026-11-06 for reading
  each off-box copy back twice a month, that Kuma would check a longer wait
  without pause, was wrong from the start. The schedule stays, so a copy
  gone bad shows within a fortnight, and `validate.sh` no longer refuses a
  monitor that would wait longer (the estate's AGENTS.md, section 6, the row
  on reading each copy back).
- Not run: on the Pi, and the media VM's agent on the VM itself.

## 7bb. Every pin a ninth time: what was run, 2026-12-02

On 2026-12-02, once the pull request of §7ba had merged, the request was for
every open gap fixable here to be fixed and everything to be updated.

**The pins.** A survey that day, with each directory's `check-tags.sh`, a
read of every pinned tag's digest, `tools/estate.py floors` and a look at the
pins neither reads, found nine releases newer than their pins and five pins
rebuilt under their tags. Debian's 39 floors were at the archive's newest
builds, and Postgres 18.7 and MariaDB 12.3 are held. Each was read, moved and
run as its directory's records say:
- personal/docs/records.md: Nametag 0.69.0, Actual 26.12.0 with the
  household job's API, lock and image, Node 26.14.0 under that image, and
  MariaDB 12.3.4 and Monica 4.1.2 rebuilt.
- apps/docs/records.md: changedetection.io 0.71.1 and SearXNG
  2026.12.1-21ec6283b.
- media/docs/records.md: Tdarr 3.11.00 and Unpackerr 1.1.0, and Radarr 7.0.3
  and Jellyfin 12.4 rebuilt.
- renovate/docs/records.md, item 11: Renovate 45.12.1.

Here:
- **Homepage v2.9.0**, of 2026-12-01, beside v2.8.0, each with this stack's
  flags on its rendered configuration (§5, the row on Homepage). Healthy in 6
  seconds at v2.8.0 and 1 at v2.9.0, "Gateway" the title on the first
  request after a start, on a second, after a restart and after a kill, and
  no warning logged. A foreign `Host` got 400 on `/`, `/api/healthcheck` and
  `/api/services`, and `custom.css` answered 200. The CrowdSec tile, read
  through the service proxy from a test copy of its summary, answered 200
  with that JSON at both, at v2.8.0 as `application/json; charset=UTF-8`
  and at v2.9.0 as `application/json` under
  `Content-Security-Policy: sandbox; default-src 'none'`. One script names
  jsDelivr at both, the icon bases, which no tile here asks for. Each
  logged the three foreign `Host`s it refused and, with no socket proxy in
  the test, the container list it could not read, and nothing else.
- **Nametag's two citations here**, in Authentik's blueprint and
  `validate.sh`, moved to 0.69.0, whose `lib/auth.ts` is 0.68.0's byte for
  byte.
- **`debian:trixie`, the tests' image**, moved to its build of 2026-11-23,
  Debian 13.8, whose 78 packages include the C library at 2.41-12+deb13u5,
  OpenSSL at 3.5.9-1~deb13u1 and zlib's security update. In it
  `tests/sudo-rs.sh` passed 81 checks of 81, with sudo-rs 0.2.5-5+deb13u1,
  and `tests/ssh.sh` 102 of 102, with OpenSSH 1:10.0p1-7+deb13u4.
- **AdGuard Home v1.0.1**, of 2026-12-01, which a last survey before the
  commit found, moved here and on the standby together, as §7bd records.
- Not run: on the Pi.

## 7bc. The open gaps fixed here: what was run, 2026-12-02

The same request asked for every open gap fixable here to be fixed. Three of the
gateway's were, each below, and each item says what closed it. Running the apps
and personal VMs' copies off the house against S3 for theirs (their
docs/gaps.md, items 19 and 11) found a fault in the S3 key every host's page
gave, fixed in all four pushes and pages, the last block below.

**§7.39, AdGuard's 53 from outside the private ranges.** `forward` now drops 53
arriving on `LAN_IF` from every source outside 10.0.0.0/8, 172.16.0.0/12 and
192.168.0.0/16, below the drop of callers outside `lan_nets` to Traefik and
above the bridges' accept (§5, the row on AdGuard's 53). `validate.sh` walks it
both ways on the fixture: a forward of 53 from the internet must stop, and a
routed segment's 53 must reach AdGuard. Run:
- **In scratch namespaces**, the fixture's rendered `gateway.nft` in one
  standing in for the Pi, `gw-dns` and AdGuard's address in a second, and the
  router's side in a third, with 53 on `PI_LAN_IP` DNAT'd to AdGuard as netavark
  does. A stand-in resolver answered the LAN (192.168.0.50) and a routed private
  segment (10.99.0.5), over UDP and TCP, and the internet (203.0.113.5) and the
  carrier's shared range (100.64.7.7) went unanswered over both. The same rules
  without the drop answered all four.
- **Three faults planted** in copies of the tree, each failing `validate.sh` on
  the fixture: the drop removed, the drop moved below the accept of DNAT'd
  connections to the bridges, and the drop narrowed to sources outside
  `lan_nets`, which stopped the routed segment.
- **The strict run of all eight**, as CI runs them, first failed the failover
  fixture, where `IOT_SUBNET` is set: the routed segments were walked with the
  IoT network among them, and `iot_forward`'s grant, which matches only part
  of them, was read as one that may not grant. The IoT network is now left out
  while `IOT_SUBNET` is set, since the IoT check asks for that grant itself,
  and what is left must be admitted whole. On that fixture the unbroken copy
  passed and five faults failed: the three above and two more. Widened to
  every source, the drop stopped the LAN's 53 as well, and with
  `iot_forward`'s grant removed the IoT check failed. The three above failed
  again on the first fixture.

**§7.27, Squid's repeated tails and the prune.** Squid now writes `cache.log`
and its access log to stderr, and keeps a copy of the access log for
`cache-report.sh` as `access-report.log` (§5, the row on Squid's logs). Vector
files its lines by the journal's stamp, as every container's, and its parse of
Squid's own stamps is gone. `gateway-log-prune` runs `log-prune.sh`, which
removes a day directory once its name is more than `LOG_RETENTION_DAYS` days
old, in `TZ`'s zone, and anything else by its mtime, as before. Run:
- **The prune** on a scratch archive in Sydney's zone: 21 day directories,
  today's and the 20 before, each last written just after the midnight ending
  its day, the one of 18 days before written again as a repeat would write it,
  and two others, one 20 days old and one new. At 14 days the old unit's `find`
  kept 18: every day to 15 days before and the repeat's, which it would have
  kept 14 days more. `log-prune.sh` kept 16, today's and the 14 days before it
  and the new directory, and removed the repeat's day and the old one. A `DAYS`
  of `1x` exited 2 and a missing archive 1, each saying why. Shellcheck was
  clean.
- **Squid as the gateway ran it**, in the pinned rock, Squid 7.7, under Docker
  29.9.2 with `shutdown_lifetime 3 seconds`: Pebble's stop logged Pebble's lines
  and none of Squid's, while `cache.log` in the stopped container ended with
  Squid's stop lines, "Exiting normally" and the resource summary among them. A
  request, Squid killed and restarted by Pebble, a second request and a stop:
  the first request's line reached the container's log twice, the second's once,
  and the stop lines never.
- **Squid with its logs on stderr**, the same steps: each request's line reached
  the container's log once, the copy held both, and at the stop Squid's lines
  reached the log, "Exiting normally" and the resource summary once each. The
  access log first went to stderr from Squid itself and then through its log
  daemon, the same each way, and the daemon was kept. A copy in a directory the
  image lacks stopped Squid: its log daemon could not open the file, and Squid
  exited at its first write. The four tails a start leaves behind do not build
  up: two seconds after a restart four ran as the gateway ran Squid, and eight
  changed, and after three restarts four ran either way.
- **The gateway's whole rendered `gateway.conf`**, from the fixture, in the same
  rock with this stack's `no-new-privileges`, dropped `NET_RAW` and PID limit:
  Squid started, a request was refused with 403 and logged once, still once
  after Pebble's restart, the second request once, `cache-report.sh`'s read of
  the copy found both, and the stop logged "Exiting normally" and the resource
  summary. Its only warnings were the configuration's, at each parse: ranges
  covered by wider ones, Via and `no_suid`.
- **Vector 0.63.0's `validate`** passed the rendered `vector.yaml` without the
  parse.
- Not run: on the Pi, under Podman, or a Squid that failed by itself.

**§7.35, the personal VM's side of Authentik.** Applied whole on 2026-12-01
(§7as) but neither read back nor run. Here the pinned Postgres and Authentik
2026.8.7, server and worker as `identity.yaml` runs them, with the committed
blueprints, the fixture's `.env` and a bootstrap token of the test's, under
Docker:
- **From empty**, the worker applied all three blueprints in 135 seconds. Every
  entry of `access.yaml`'s personal block was then read back through the API:
  the group `personal`, 13 applications each bound to it, 8 forward-auth
  providers each served by the embedded outpost, 5 OpenID clients, each
  confidential with the authorization code grant alone and `Personal email`,
  Wallos's with `Wallos household account` as well, the two mappings, and
  `actual-bot`, deactivated and in no group.
- **The two expressions, run** by Authentik's test of a mapping, which evaluates
  it with `request.user` the account named
  (`PropertyMappingEvaluator.set_context`,
  `authentik/core/expression/evaluator.py` at 2026.8.7). For a member of
  `personal` whose account has `email_verified: true`, `Personal email` gave
  that address and `true`, and `Wallos household account`
  `{"wallos_account": "household"}`. For a member without the attribute, `false`
  and the same account. For an account outside `personal` with the attribute,
  `true`, and `{}` from Wallos's.
- **Nametag's secret emptied.** The worker restarted without it and
  `access.yaml` applied again in place: successful, Nametag's client and
  application left standing, the drift `--check` names (§7ax). From empty
  without it, all three blueprints applied and Nametag's client and application
  alone of the block were absent, the two expressions answering as before.
- Not run: a sign-in through any of the five clients, which the personal VM's
  gap 3 keeps.

**The S3 key every host's page gave.** No MinIO image was to be had:
`docker.io/minio/minio:latest` answered "not found". Two of its `RELEASE` tags
did not pull here either, nor did quay.io's `latest` and one of its `RELEASE`
tags, nor `bitnami/minio:latest`. The stand-in was SeaweedFS 4.56,
`weed version` "30GB 4.56 604d39101", the image of 2026-11-30 by digest:
`weed mini` with its S3 gateway, versioning on, and a static configuration whose
identities each hold an IAM policy as written, with `-s3.iam=false` so that
those policies decide. Each host's push and `tools/offbox-verify.sh` ran from
the tree, with rclone 1.60.1 and age 1.1.1 as Debian 13 ships them. Run:
- **The scope the pages gave**, `s3:ListBucket` on the bucket and
  `s3:PutObject`, `s3:GetObject` and `s3:AbortMultipartUpload` on its objects:
  every upload refused, `AccessDenied`, whatever ACL rclone sent. rclone 1.60.1
  sends one with every upload, `private` when none is set (`backend/s3/s3.go`,
  `NewFs`), and SeaweedFS, as AWS documents of itself, asks `s3:PutObjectAcl` of
  an upload that sets one (`weed/s3api/s3api_object_upload_acl.go`). With
  `s3:PutObjectAcl` granted for `bucket-owner-full-control` alone, that upload
  landed and rclone reported it failed, 403: its read of the head back names the
  version the upload returned (`Update`, `headObject`), which needs
  `s3:GetObjectVersion`.
- **The scope the pages now give**, both added, `s3:PutObjectAcl` only where
  `s3:x-amz-acl` is `bucket-owner-full-control`: `private` and `public-read`
  refused, `bucket-owner-full-control` uploaded, 7 MiB in parts of 5 MiB
  uploaded, and the key's delete of its own upload refused. A key holding
  `s3:DeleteObject` as well deleted it.
- **Each host's push, as in the tree**, its `S3_WRITE` passing
  `--s3-acl bucket-owner-full-control`, under the new scope: each of the four
  pushed, exit 0, and said "This credential could not delete the probe it
  wrote." Media's sent 12 MB in three parts, by `RCLONE_S3_UPLOAD_CUTOFF` and
  `RCLONE_S3_CHUNK_SIZE` of 5M, and apps' sent one archive and then caught up to
  the next. A second run with nothing new probed again, exit 0, and
  `offbox-verify.sh` read each copy back whole. Under a key that could delete,
  `--force` pushed and then failed, exit 1, naming its page. Each copy, fetched
  with the scoped key and decrypted, was its archive byte for byte.
- **What the scoped key cannot do**: delete the newest copy, which stayed
  listed. Nor could it list versions, upload with `public-read` or suspend
  versioning, which stayed `Enabled`. Each was refused, `AccessDenied`. A
  version delete rclone 1.60.1 could not send: given a version's name, it listed
  the versions and then reported the file missing, for every key. Sent directly
  and signed by hand, a `DELETE` naming a `versionId` was refused, 403
  `AccessDenied`, for the scoped key and for one holding `s3:DeleteObject`, on
  the older version and the current. The same request from the admin key removed
  the version, 204. The scoped key's `HEAD` gave the current version's ID, as
  the manual check on docs/01-install.md takes it.
- **A replaced copy**: after the admin key wrote over the newest apps copy,
  `offbox-verify.sh` failed, exit 1, "The remote lists 16 for … not the 3146680
  bytes pushed". The server logged no panic.
- Not run: AWS, whose IAM this stands in for, a bucket with ACLs disabled, B2
  and the hosts themselves.

## 7bd. AdGuard Home v1.0.1 on the Pi and the standby: what was run, 2026-12-02

A last survey before the commit found AdGuard Home v1.0.1, of 2026-12-01, two
commits after v1.0.0: "AGH-547 client_v2: fix the web UI regressions" and a
sync with master. Its configuration schema stays 35
(`internal/configmigrate/configmigrate.go` L5), and dnsproxy v0.86.0 and
urlfilter v0.23.4 are unchanged. Read between the two tags, for every endpoint
the scripts on both hosts call:
- **The query log.** `limit` and `offset` are now read as numbers from 0 to
  2147483647, and naming either lifts the 50,000 entries a page may scan
  (`internal/querylog/http.go` L349-L366), where v1.0.0 lifted it for
  `offset` alone. `make vacuum-report` named `limit=500`, so each of its
  pages short of 500 entries would read to the end of the log. It names no
  limit now, and AdGuard's own is the same 500 (`searchparams.go` L11-L15).
  §5 has the row.
- **Caching.** Every answer under `/control/` and `/apple/` carries
  `Cache-Control: no-store, no-cache, must-revalidate, proxy-revalidate`,
  `Pragma: no-cache` and `Expires: 0` (`internal/home/middlewares.go`
  L62-L77), which only the login set before.
- **New and deprecated.** `PUT /control/safebrowsing` and
  `PUT /control/parental` arrive, and the POSTs to their `enable` and
  `disable` are deprecated, to go in v1.2.0. No script here calls any of them.
- **Configuration.** AdGuard now refuses a `clients` block without
  `runtime_sources`, and a persistent client's `upstreams_cache_size` of
  4 GiB or more (`internal/configmgr/clients.go` L101-L124). Nothing here
  writes `AdGuardHome.yaml`.
- **The web interface.** `adg.css` gives the dark theme a green
  `--product-primary-60`, which the theme's `:root, :root[data-theme]`
  outranks. The theme sets 59 custom properties, 18 of them its own `--lg-`
  names, and v1.0.1 defines each of the other 41, as v1.0.0 did.
- **The rest.** Every other range the scripts and pages cite holds the same
  code, some of it at new lines, and those citations moved:
  `internal/home/config.go` L311-L316 and L690-L692,
  `internal/filtering/http.go` L66-L183 and L356-L358, and
  `internal/home/web.go` L485-L498, L835-L839 and L898-L906. A measurement
  taken at v1.0.0, the blocklists' footprint, keeps its version.

Run in a Debian 13 test host, rootful Podman 5.4.2 under systemd with no
network, each image pulled by its pin: v1.0.0 `sha256:f00a586f0d1c`, v1.0.1
`sha256:53ab56791bd4` and adguardhome-sync v0.10.2. The Pi's AdGuard and the
standby's ran side by side as their stacks run them, each set up by its own
scripts from the tree, the Pi's from `tests/fixtures/gateway.env` with
`gateway-failover.env` over it and the standby's from `standby.env`. Each
push ran the pinned sync inside `standby-sync.sh`'s own Python: its guard,
its check of the log, its record and its compare. For the test alone, each
blocklist but filter_1 was a two-rule copy served locally and nothing stood
where Unbound stands behind AdGuard. The standby's network was
172.29.1.0/24.
- **v1.0.0 on both, from nothing.** The Pi's `adguard-setup.sh --check`
  failed on the open wizard, as it should. The converge then set the account,
  the upstream, the /32 rate limit and the rewrite, and wrote the theme for
  `main.837b557e639215f86285.css`, and `--check` passed.
  `adguard-filters.sh` added 17 lists and the vacuum's rules beside the one
  present, and its `--check` passed. The standby's setup added its 3 lists
  and served HTTPS on 3443 with a new certificate, and a second run changed
  nothing. Two pushes matched.
- **The standby moved first**, as docs/07-standby.md §9.4 orders it, its
  volumes kept: nothing logged at start, and its setup found everything in
  place. The next push ran, and `standby-sync.sh` failed it on the log,
  "AdGuard versions differ between this Pi and the standby", with the compare
  differing in the version alone, as §9.4 says it will.
- **Then the Pi**: nothing logged at start, and a wrong password refused with
  403 and the right one let in with 200. `/control/status` carried the new
  `Cache-Control`, where `/login.html` carries none.
  `adguard-setup.sh --check` failed on the theme alone, AdGuard's stylesheets
  being `031b1cf3ce5e529bb3bf` now, and the converge wrote the theme under the
  new names and removed the old. `adguard-filters.sh` found the 18 lists and
  the vacuum's rules present, and its `--check` passed. Two pushes matched,
  with schema 35 and a healthy AdGuard on both, and each host answered the
  VRRP probe's name.
- **A standby rebuilt from nothing at v1.0.1**: a push without `FORCE`, its
  guard finding nothing to erase, then one with `FORCE=1` and a third, each
  matched.
- **The vacuum's report.** A query log written for the test, 800,000 queries
  over 45 days and 125 MB, the vacuum's 307 among the last 36 hours, read for
  7 days by the report's own requests:

  | Release | Request | Pages | Each page | All pages |
  |---|---|---|---|---|
  | v1.0.0 | `limit=500`, or none | 3 | 0.08 to 0.10 s | 0.25 to 0.29 s |
  | v1.0.1 | `limit=500`, as it was | 2 | 0.39 to 0.54 s | 0.82 to 0.97 s |
  | v1.0.1 | none, as it is now | 3 | 0.08 to 0.10 s | 0.24 to 0.26 s |

  At v1.0.1 with the limit, a page short of 500 read the whole log, and an
  address that never asked took one page of 0.40 s for it, against three of
  0.25 s in all without. The whole report took 0.49 s at v1.0.0 and 1.07 s at
  v1.0.1 as the script was, and 0.51 s and 0.53 s as it is now. The four
  reports were the same, 307 queries for 6 names, 2 refused by its rule and 4
  allowed.
- **The theme in a browser.** v1.0.1 on its own, its wizard done and a
  rewrite and rules set through the API, behind a stand-in for Traefik's
  `adguard-theme` router, in Playwright's Chromium: the sign-in, dashboard,
  blocklists, rewrites and custom rules pages, light and dark. Each set
  `data-theme`, with `--product-primary-50` #8b5cf6 and `-60` #7c4ee8 in both,
  over v1.0.1's own green, cards white at an alpha of 0.58 in light and 0.09
  in dark, the field's gradients drawn and the sidebar's glass at 0.42 and
  0.05. Each of v1.0.1's two stylesheets was answered with the theme, which
  brought AdGuard's own in with `?original`. Sign-in answered 200, and no
  request failed. The ten screenshots show the same.
- Not run: on the Pi or the Zero, on arm64, with the real blocklists or with
  Unbound behind AdGuard.

## 7be. The sandbox, each host a box of root's Podman: what was run, 2026-12-02

The request was for "the tools, etc., for iterative testing as a reusable
sandbox using Podman". They are `tests/sandbox.sh` and `tests/sandbox/`, and
docs/sandbox.md is their page. A box takes the place of the test host each
round built by hand, a Docker container made afresh each time. Run on Ubuntu
24.04.5 in a cloud container, which mounts cgroup v1, with Ubuntu's Podman
4.9.3 installed for the purpose and no Docker running. Each box was Debian 13
with systemd 257.13-1~deb13u1 and Podman 5.4.2, the hosts' own.
- **The image.** `build` made `localhost/estate-sandbox:trixie` from
  `debian:trixie` by its pin, with every package `tools/host-packages.txt`
  names for any host, in 28 to 29 seconds a build.
- **cgroup v1.** systemd 257 refuses it, so a box mounts a cgroup2 hierarchy
  of its own (`init.sh`), which held no controller on this machine. In a
  box, `podman run --pids-limit` failed, "crun: controller `pids` is not
  available", and `--memory` failed, crun finding no `memory.max` to open.
  With Podman's `pids_limit = 0` a container ran. Since then a box sets that
  default and each unit's limit to none, and says so as it starts. The
  host step's `net.core.rmem_max` and `net.core.wmem_max` were refused, and
  `modprobe wireguard` found no module, each the machine's and not the box's.
- **The gateway's box.** `pull gateway` pulled its 15 images, 14 of them new,
  in 1 minute 21 seconds. `up gateway --isolated --images` made the box at
  192.168.0.2, with no network, and its preflight and host steps ran as on
  the Pi. The host step made Podman's settings, 8 networks, 22 volumes and
  the secrets. It set up the security updates and sudo-rs and warned that no
  account has an SSH key the policy takes. Quadlet's units went to
  `/etc/containers/systemd/gateway`, and Authentik's three services started.
  §7bf ran in this box.
- **What starts at boot.** A box's systemd starts every unit installed, as a
  host's does, so each start of the box brought up the whole gateway, not
  Authentik alone. Of its containers, 13 ran, the 7 of those with a health
  check healthy, and five did not, each for want of the internet or of a step
  not run:
  - Traefik had restarted 47 times, failing to fetch its CrowdSec plugin as
    it starts.
  - CrowdSec restarted, its hub upgrade unable to reach
    `version.crowdsec.net`.
  - Unbound ran unhealthy, its check resolving `cloudflare.com` through root
    servers it cannot reach.
  - wg-easy failed for the missing WireGuard module.
  - Uptime Kuma failed, its image never made: the `stack` step builds it, and
    the host step alone had run. docs/sandbox.md says so now.
- **Commands that outlive `run`.** `run` starts its command as a unit of the
  box's systemd. A stand-in started from one with `podman run -d` went quiet
  when the unit ended. systemd stopped everything in the unit's cgroup,
  `conmon` among it, so the container ran on with no log. Its stop failed,
  "conmon exited prematurely, exit code could not be retrieved", and its
  process outlived it, still holding its address when the stand-in was made
  again. The unit is `KillMode=process` since, and a container started the
  same way kept its `conmon` past the unit's end, then stopped and was
  removed cleanly.
- **Health checks.** Podman runs each container's health check as a unit
  named for the container's ID, and a check that fails while its stack
  starts fails that unit, so every start left the box's systemd degraded.
  `up` now counts those units and names any other that failed.
- **Each command**, in the gateway's box after §7bf, run by a script:
  - `sync`: a file new to the tree went in with the rest, 436 files, and once
    deleted from the tree it was removed from the box, 435 files and 1 gone.
  - `snapshot gateway signin`: 620 MB, the box's committed image with its
    volumes beside it. Started again, the box had Authentik ready after 36
    seconds.
  - The box broken: `.env` removed, and robin's account deleted from
    Authentik, 8 rows with its links, group, sessions and authenticator.
  - `restore gateway signin`: the account and `.env` back, and Authentik
    ready after 84 seconds.
  - `down`, then `up`: everything kept, and Authentik ready after 131
    seconds. `ls` listed the stopped box and the snapshot. `up` noted that
    the box keeps the network and images it was made with and runs a
    snapshot's image.
  - The LAN: `up standby` and `up renovate`, not isolated, made
    `estate-sb-lan`, 192.168.0.0/24 with the router's 192.168.0.1 for its
    gateway, and put the boxes at 192.168.0.3 and 192.168.0.24, the
    fixtures' addresses, each with its default route through 192.168.0.1.
    Each reached the other's SSH, which answered as OpenSSH 10.0. `rm`
    removed both with their volumes and left the network for the next.
- **The host tests on Podman.** `tests/sudo-rs.sh` and `tests/ssh.sh` now
  start their Debian 13 container with Podman where Docker is absent. They
  passed here, 81 cases of 81 and 102 of 102.
- **`check`.** Its first run failed one check of the failover fixture's,
  "net.ipv4.ip_nonlocal_bind is 0 and DNS_VIP is not on this host": the box
  held the gateway's address, so the gateway's validate.sh took it for the
  Pi and asked its kernel. The box now holds one of the documentation's
  addresses, as CI's runner holds none of the hosts'. Then all eight runs
  passed, as CI makes them, in 41 seconds: standby 21 OK, media 22, apps 19,
  personal 19, renovate 17, gateway 112, gateway-failover 125 and gateway-pi
  85, Quadlet's generator reading every unit of each.
- Not run: a whole install of any host, the VMs' rootless stacks, the
  services that need the internet in a box on the LAN or a box on a cgroup2
  machine, where every limit applies.

## 7bf. Sign in with Apple and with Google: what was run, 2026-12-02

The request was to "add support for apple id and google sign in to authentik
to streamline media signup". `sources.yaml` declares both, each on while
`.env` holds all of its values, and an invitation's page offers a button for
each. docs/01-install.md says how to set them up, under Sign in with Apple or
Google, and §5 has the rows. Run in §7be's box on Authentik 2026.8.7, the
tree's blueprints applied by
`scripts/authentik-blueprints.sh`, with stand-ins for both providers, since
the box has no internet and the providers no accounts for a test:
- **The stand-ins.** One HTTPS server at 172.28.0.250 on `gw_edge`, with a
  certificate from a CA made for the run, answered as `accounts.google.com`,
  `oauth2.googleapis.com`, `www.googleapis.com` and `appleid.apple.com`. A
  drop-in for each of Authentik's containers, for the test alone, gave those
  names that address (`AddHost`) and its requests the CA
  (`REQUESTS_CA_BUNDLE`). The server gave each provider's published
  configuration and keys. It answered the exchange of a code with a signed
  identity and Google's profile request with the profile. The test's client
  stood in for the browser, coming back from each provider with the code its
  page would have given. The server checked what Authentik sent. Google's
  client ID and secret matched. Apple's client secret, which Authentik signs
  itself, verified as ES256, by key `SBX0KEY001` of team `SBX0TEAM01` for the
  Services ID, against the public half of a P-256 key given to `.env` on one
  line, as docs/01-install.md gives it. The values reached the box's `.env`
  through `up --env`, from files outside the tree.
- **Found and fixed on the way.**
  - The first apply of `enrollment.yaml` with the invitation moved to order
    25 removed its old binding at order 10. With that gone, the worker's
    apply of `sources.yaml`, which applies `enrollment.yaml` first, failed on
    the removal: "RelatedObjectDoesNotExist: FlowStageBinding has no
    policybindingmodel_ptr". For an absent entry that finds nothing,
    Authentik builds an unsaved binding to delete
    (`blueprints/v1/importer.py` at 2026.8.7). The exception escaped the
    worker's task and left `sources.yaml`'s status unknown, so
    `authentik-blueprints.sh` found Authentik matching. The entry is now
    guarded by a `!Find` of the binding, and the script holds each
    blueprint's last apply to having succeeded (§5's rows).
  - With no provider set, Authentik refused `sources.yaml`'s entry for the
    sign-in page's stage, "When no user fields are selected, at least one
    source must be selected". It validates an entry whole, not merged with
    the stage it updates (`stages/identification/api.py`), and the entry
    named only the stage's sources. It now states upstream's user fields,
    `email` and `username`, as `require-mfa.yaml` does.
  - The refusal without an invitation suggested connecting Apple or Google
    while neither was on. It now names only the providers that are on, and
    says nothing of them while none is.
- **Neither provider set.** The apply disabled Authentik's bootstrap
  blueprint and matched. The sign-in page offered no button and the join
  page no provider. Without an invitation the join page refused, "Joining
  the household takes an invitation link.", and
  `household-source-authentication`, opened directly, refused, "Flow does
  not apply to current user." pat joined by password from `make invite`'s
  link, enrolled an authenticator app as the second factor and was signed
  in, in `jellyfin-users`. The same link again: "This invitation has been
  used or has expired. Ask for a new one."
- **Both set.** With the stand-ins' values in `.env` and the worker
  restarted, the script found each provider set in `.env` and absent from
  Authentik, and the sign-in page offering neither. It applied
  `sources.yaml` and matched. `make invite` now added that the page offers
  Sign in with Apple and Google, and the page showed "Continue with Apple"
  and "Continue with Google" above "Or choose a username and password."
  Then:
  - alex joined by Google from that page: sent to `accounts.google.com` with
    the scope `email profile` and Authentik's callback, then back to
    `household-enrollment`, which asked only for a username and a name and
    offered `alex.member` and "Alex Member" from Google's profile. With an
    authenticator app enrolled, alex was signed in, in `jellyfin-users`.
  - robin joined by Apple: sent to `appleid.apple.com` with `email name` and
    `form_post`, then back to the same prompt, which offered neither a
    username, the address being a relay at `privaterelay.appleid.com`, nor a
    name, as Authentik never reads Apple's. The rest went as alex's.
  - sam, holding pat's address at Google, with no invitation and then with
    alex's spent one, was refused at the enrolment and given no session, the
    first time with "Joining the household takes an invitation link." and
    "Already a member? Sign in as usual, then connect Apple or Google from
    your account's settings." Matching by Google's identifier, not the
    address, kept sam out of pat's account.
  - alex by Google and robin by Apple signed in again, each through
    `household-source-authentication`, which asked for the authenticator
    app's code and then signed them in. The sign-in page showed Apple's and
    Google's buttons below its Log in button.
  - Authentik then held three members, each in `users/household` and
    `jellyfin-users`, with alex linked to Google and robin to Apple by the
    providers' identifiers. No invitation was left, and each blueprint's last
    apply had succeeded. alex's and robin's stored passwords were empty,
    which Django counts usable and which matches nothing, an empty password
    included.
- **Both switched off.** With the values emptied and the worker restarted,
  the script found each provider on in Authentik without its credentials in
  `.env`, applied `sources.yaml` and matched. Both sources stayed, switched
  off, with both links. The sign-in page offered no button and the
  join page no provider. Its refusal without an invitation named neither.
  Each provider's sign-in and callback answered 404, and nobody was signed
  in. `make invite` no longer mentioned Apple or Google.
- **Both on again.** With the values back, the script found each provider
  switched off and the sign-in page offering neither, applied and matched.
  alex by Google and robin by Apple signed in through the links kept, each
  with the second factor.
- **The pages**, in Playwright's Chromium from the box's network: the join
  page's two buttons touched in the first screenshot, and a margin of 0.5rem
  parts them since.
- Not run: against Apple or Google themselves. The sign-in page's Apple
  button runs a script it loads from Apple, so robin's return went through
  Authentik's link for Apple, the one the join page offers. A browser's
  handling of Apple's cross-site POST back to Authentik was not tried either.

## 7bg. Sign in with GitHub, groups by invitation and the sign-in pages' look: what was run, 2026-12-03

The request was to "add GitHub sign in support", to "style Authentik with an
expressive liquid glass design" and to "verify Authentik blueprints and setup
automatic group assignment based on invite". `sources.yaml` declares GitHub
beside Apple and Google, `enrollment.yaml` gives an account the groups its
invitation names, judged by `household-enrollment-invited`, and `look.yaml`
gives the default brand `look.css`. docs/01-install.md says how to set up each,
03-security.md describes the look, and §5 has the rows. Run in §7be's box on
Authentik 2026.8.7, the tree's blueprints applied by
`scripts/authentik-blueprints.sh`, with a stand-in server as in §7bf, since the
box has no internet:

- **Every blueprint from empty.** The box removed with its volumes and made
  again from the fixtures, then the host step, the stand-in's drop-ins and
  Authentik's containers, and the database volume removed and made again by the
  host step. The `authentik` step then converged an empty database: Authentik
  migrated and made its embedded outpost and signing key, the worker's own first
  pass over 36 blueprints was waited out, the script disabled the bootstrap
  blueprint and set impersonation, and Authentik matched, in 4 minutes 24
  seconds. The check named akadmin's missing second factor alone, as on any
  first install, and a second converge, as `make reload` runs it, found
  Authentik already matching. That state was kept as the snapshot
  `gateway/r16-converged`, which every later run started from.
- **The stand-in.** One HTTPS server at 172.28.0.250 on `gw_edge`, with a
  certificate from a CA made for the run, answered as `github.com`,
  `api.github.com`, `token.actions.githubusercontent.com` and
  `api.pwnedpasswords.com`, beside Google's and Apple's names. Drop-ins for
  Authentik's containers, for the test alone, gave those names its address and
  its requests the CA. As GitHub it held an OAuth App's client ID and secret
  made for the run, checked both and the PKCE verifier at the exchange of a
  code, and served four accounts: alex (number 1001, login `Alex-Hub`), alex
  renamed (1001, `alex-renamed`), another account holding `Alex-Hub` (2002) and
  sam (3003, `SamCodes`). As Have I Been Pwned it answered each range with
  twelve made-up suffixes, and with the suffix of two passwords made breached
  for the run, one on 3861493 lists and one on 412, or on demand with 503 or not
  at all.
- **Groups by invitation.** Groups made for the run: `household-music`, marked
  `gateway_invitable`, `household-unmarked`, not marked, and three marked that
  the policy refuses, `household-sneaky` beneath `gateway-admins`,
  `household-super` a superuser group and `personal`. Then:
  - `authentik-blueprints.sh --check`, which `make smoke` runs, named
    `household-sneaky`'s parent and the three marks the policy refuses, each
    with where to remove it.
  - `make invite` refused eight lists, each with why and what a link may name,
    and left no link: `gateway-admins`, `household-unmarked`,
    `household-sneaky`, `household-super`, `personal`, `no-such-group`,
    `jellyfin-admins` and `jellyfin-users,gateway-admins`.
  - pat joined by `make invite FOR=pat GROUPS=jellyfin-users,household-music`,
    whose link named both groups. A breached password was refused, "Password
    exists on 3861493 online lists.", then pat chose another, enrolled an
    authenticator app and was signed in, in both groups. The spent link again:
    "This invitation has been used or has expired. Ask for a new one."
  - quinn joined by a link that named no group, and riley by one made in
    Authentik's admin interface, which names none: each in `jellyfin-users`
    alone.
  - Two links forged in Authentik, one naming `gateway-admins` and one
    `jellyfin-users` with `household-sneaky`, were refused as they were opened:
    "This invitation names a group nobody joins by invitation. Ask for a new
    one."
  - `household-music` unmarked while sam was at the prompt: the join stopped and
    nothing was written, but the page said "Unknown error". Found and fixed: a
    write whose policy fails is skipped, and the stage after it, finding no
    account, ends the flow so (`flows/markers.py` at 2026.8.7). A deny stage,
    `household-enrollment-not-joined` at 35, judged as it is reached, now stands
    where no account was written. With it, the same change under sam2's join
    ended "This invitation no longer lets anyone join. Ask for a new one.", and
    taylor's, by an unchanged link, went past it into `household-music` and
    `jellyfin-users`.
  - The run's groups were removed after, and `personal`'s mark with them.
- **GitHub.** With the stand-in's values in `.env` through `up --env` and the
  worker restarted, the script found GitHub set in `.env` and absent from
  Authentik, applied `sources.yaml` and matched, in 28 seconds. The source took
  PKCE `S256`, the invitation's mapping and the username's, matching by GitHub's
  number, and one key of GitHub Actions', fetched from
  `token.actions.githubusercontent.com` as it was saved. The sign-in page
  offered GitHub, and `make invite` said so. Then:
  - alex joined by GitHub from an invitation's page: sent to `github.com` with
    `read:user user:email`, an `S256` challenge and Authentik's callback. The
    stand-in verified the client and a 128-character verifier, and Authentik
    read `/user` and `/user/emails` with the token. `household-enrollment` asked
    only for a username and a name, offering `alex-hub` and "Alex Hub". With an
    authenticator app enrolled, alex was signed in, in `household-music` and
    `jellyfin-users`, linked to GitHub's 1001, with no password set.
  - alex signed in again by GitHub, through `household-source-authentication`
    and the code, and again once the stand-in had renamed the account
    `alex-renamed` under the same number.
  - The other account holding `Alex-Hub` was refused without an invitation, with
    "Joining the household takes an invitation link." and "Already a member?
    Sign in as usual, then connect GitHub from your account's settings.", and
    with alex's spent link, "This invitation has been used or has expired. Ask
    for a new one." It was given no session.
  - sam joined by GitHub while the range API failed, as `samcodes` in
    `jellyfin-users`, since a join by a provider sets no password.
  - A provider planted with the GitHub source in `jwt_federation_sources`: the
    check named it twice, as declared by no blueprint and as admitting any
    GitHub Actions workflow's token. It was removed.
  - With Google's values beside GitHub's, the page offered both. With neither,
    both sources were switched off with their links kept, the page offered none,
    GitHub's start and callback answered 404 and nobody was signed in. With
    GitHub's values back, alex signed in by the link kept.
- **The look.** In Playwright's Chromium on the box's network, through §7bh's
  Traefik: the sign-in and join pages, light and dark, wide and phone-sized,
  drew with nothing refused in the console. The admin interface's flows and
  applications and the user interface's library and settings, light and dark,
  were drawn with the brand's styles, then with them cleared. Seven of the eight
  pairs matched byte for byte. The eighth, the applications page in light,
  differed in eleven pixels of anti-aliasing in the header's "API" label, the
  same to the eye at four times the size. Those pages were drawn in sessions
  opened by a recovery link, which Authentik draws without the brand's styles,
  so the pairs showed nothing of them, and §7bi made the comparison again signed
  in. With the styles cleared, the check named the brand that answers for
  `auth.<domain>` as not drawing the pages in `look.css`, and the converge put
  the file's 20,029 bytes back.
- Not run: against GitHub itself, so neither an OAuth App's real set-up nor what
  GitHub really sends back, and no sign-in in a browser on the LAN through the
  Pi's certificate (gaps.md, 50).

## 7bh. Authentik hardened by its own guide, and the gateway and DMZ audited: what was run, 2026-12-03

The request was to "harden Authentik by following this guide", Authentik's
security hardening guide, and to "audit the security of the gateway and DMZ".
03-security.md, under Hardening, by Authentik's own guide, says what was taken
and why the rest was not, and the audit is
`../docs/security-audit-2026-12-03.md`. Run in §7bg's box after its runs,
through a Traefik of the run's own, and in network namespaces on this machine:

- **The test Traefik.** The estate's own was masked for the run, and the same
  image, v3.8.0, started at Traefik's address on `gw_edge` with the gateway's
  rendered static and dynamic configuration, published on the box's LAN address.
  Two changes: CrowdSec's plugin, which Traefik fetches at each start, was left
  out, with a headers middleware of its name standing in, and a certificate from
  the run's CA served the domain. Requests came from the box's own LAN address,
  through the routes' chains as a LAN device's would.
- **Headers.** Every Authentik page through it carried `authentik-csp`, HSTS and
  `X-Frame-Options: DENY`. An upload came back under Authentik's own policy,
  `default-src 'none'; style-src 'unsafe-inline'; sandbox`, through Traefik and
  straight from the server alike, and 404 without its token.
- **Writes refused.** Through Traefik with a superuser's token, POST, PUT, PATCH
  and DELETE to expression policies, property mappings, OAuth sources' mappings,
  prompts, blueprints, the blueprint import and CAPTCHA stages came back 418, 57
  requests in all: among them a slash encoded as `%2F` or `%2f`, every slash
  encoded, a letter encoded (`%65xpression`), the path in capitals or without
  its last slash and the method in lower case. A read came back 200.
- **The client's address.** A failed sign-in naming 203.0.113.9 in
  `X-Forwarded-For` was logged and scored as 192.168.0.2, the box, through
  Traefik, and as 172.28.0.1, the bridge, sent straight to the server.
- **Turning away.** pat signed in through Traefik, answering the passkey offer
  "later", which scored the box's address +1. Five failures from it followed,
  three wrong passwords, a wrong code and a wrong password for `nobody-at-all`,
  whose password page showed what was typed and an avatar of its initials. They
  brought the address's scores to -6, the name that matches no one scoring at
  the name and again at the password. Its sixth visit was turned away before a
  name was asked, "Too many sign-ins from this device have failed. It can try
  again within the hour.", while pat, straight to the server from another
  address, signed in. With the box's scores deleted through the API, pat signed
  in from it again. Each score was due to expire an hour after it was made.
- **Alerts.** Six failed sign-ins from the runs above, and one each of a
  suspicious request, a configuration error, a configuration warning, a policy
  exception and a property mapping exception raised by hand, put eleven notices
  in akadmin's bell, akadmin being in `gateway-admins`. A `model_updated` raised
  beside them put none.
- **Have I Been Pwned.** pat's breached password at joining, in §7bg, and at a
  change: "Password exists on 412 online lists." With the stand-in answering
  503, the change failed with "not enough values to unpack (expected 2, got 1)",
  and with it stopped, after 47 seconds, with a message naming
  `api.pwnedpasswords.com` and a connection that timed out. pat's own then went
  through. The stand-in saw only the first five hex digits of each SHA-1, one
  range for each password tried. The test's client first sent the change without
  the Referer a browser sends, and the flow answered 500, so the change was run
  again with it.
- **Impersonation and avatars.** Before the converge Authentik drew avatars by
  `gravatar,initials`, and the check said so. The converge set initials alone,
  and pat's avatar came back as a `data:` image. akadmin's impersonation of pat
  was answered 401. With impersonation turned on, no reason asked and Gravatar
  put back by hand, the check named all three and the converge set them back.
- **The initial-setup flow.** Authentik held itself set up, akadmin with a
  usable password and the out-of-box blueprint `default/flow-oobe.yaml` enabled.
  `/` sent the browser to the sign-in page and so did `/setup`, which answered
  HEAD with 503, and the flow itself, opened directly, admitted no one: "Access
  the authentik setup by navigating to https://auth.home.fixture.test/".
- **An app password at the outpost.** An app password of akadmin's, a superuser
  in `gateway-admins`, was made for the run. Through Traefik to `api.<domain>`
  on `chain-authenticated`, a request with none, with it as Basic and with it as
  Bearer was each sent to sign in. Straight to the outpost from Traefik's
  address, run in Traefik's network namespace, none and Bearer were sent to sign
  in, and Basic came back 200 as akadmin,
  `X-authentik-groups: authentik Admins|gateway-admins`. From the box's own
  address, which is no trusted proxy, the outpost answered 404. The app password
  was then deleted. A first try through Homepage's route answered 403 to every
  request, the box being outside `ADMIN_SUBNET`, so it tested nothing of the
  outpost.
- **Tokens.** Authentik then held two: the embedded outpost's, which Authentik
  manages, and the run's own administrator token, with an expiry.
- **The pages in Chromium.** With `img-src 'self' data:` in the test Traefik,
  Playwright's Chromium drew the sign-in and join pages, a recovery link's
  landing for akadmin and for pat, the admin interface's overview, flows,
  applications, policies, reputation scores, event log, brands and settings, and
  the user interface's library and settings. No image, connection or frame was
  refused on any of them. On the applications page, the documentation panel was
  refused script built from a string, `script-src` naming `eval`, and raised a
  page error, the panel left blank. The admin pages after it, in the same
  document, listed that refusal and no other. A sign-in drawn by the page, from
  the name to the password and the code, with the passkey offer answered
  "later", landed on the library with nothing refused. Its first try timed out
  at the code, as the identification page holds hidden fields of the same names
  for password managers, and the test's driver now fills each stage's own field.
- **The firewall.** `gateway.nft`, rendered from the fixtures, was loaded into
  network namespaces on this machine standing in for the Pi, a LAN device, a VM,
  an internet address arriving on the LAN interface as a forward on the router
  would bring it, a DMZ host, a WireGuard peer and the containers, with rules of
  the run's own standing in for netavark's port forwarding and masquerade. Of 57
  connections, each wanted open or refused, 56 went as wanted, and the
  internet's reached Squid on 3128. With the new drop in `forward`, all 57 did.
  The audit's finding 7 tabulates them.
- **Plants.** `validate.sh` on the tree without the Squid drop failed once, at
  the walk for a caller from outside the LAN to 3128, and with `authentik-csp`'s
  images back at the guide's `https: data:`, once, at the images' sources. Each
  exited 1.
- **Found and fixed on the way**, beside the audit's three findings, each above:
  `access.yaml` cited the 2026.8.4 outpost for taking an app password whatever
  `intercept_header_auth` says, and now cites 2026.8.7 and this run.
- **Typography.** `tools/estate.py typography` now also reads docstrings,
  messages a script prints from a here-document, quoted sentences and C-style
  comment lines. It found 76 semicolons and spaced dashes standing for a dash
  across every host's scripts and the tools, in comments, docstrings, messages
  and quoted sentences, and each was rewritten. It had passed over a quoted
  sentence that names a variable, and one that opens on its semicolon to carry
  on the string before it. Read as words, those held 31 more. Looser scans and
  searches, read line by line, found 15 that the check's patterns still miss,
  among them a semicolon after a bracket, after a name in capitals or before
  one. Each was rewritten. Every host's alert now joins the thresholds crossed
  with full stops, and each VM's the units not active, where semicolons joined
  them.
- Not run: on the Pi, with the router, a real DMZ host or a household peer, or
  through CrowdSec's plugin. On the Pi, netavark's own rules forward the
  published ports, and `validate.sh` walks the same rendered rules at every
  change.

## 7bi. PurpleCoral in Authentik's place: what was run, 2026-12-03

The request was to "improve on the design and appearance of Authentik" by its
own pages on customising the user interface, branding and the flow interface,
and to "integrate the PurpleCoral branding and logo in place of Authentik's".
03-security.md, under Authentik's look, says what was taken and why, and
decisions.md row 37 records the choice. Run in a new box of the sandbox
(`../docs/sandbox.md`) at Authentik 2026.8.7, with §7bf's stand-ins and a test
Traefik as in §7bh, the pages drawn in Playwright's Chromium for pat, a member
with a second factor and in the administrators' groups, signed in through the
sign-in page:

- **From empty.** `setup.sh --only authentik` against an empty database took
  4 minutes 37 seconds, and the check then named only akadmin's missing second
  factor, as on any new install. The default brand held the title PurpleCoral,
  the logo named by `%(theme)s`, the icon and the reef. The sign-in flow held
  the heading "Sign in", stacked.
- **Served by Authentik.** Through the test Traefik, the light logo came back
  200 as `image/svg+xml` with `nosniff`, and `make smoke`'s check of the brand,
  run in the box, found all four files served as `config/static/authentik/brand`
  holds them.
- **Put back.** With the brand's logo, title and interface settings set back to
  Authentik's own and the heading to "Welcome to authentik!", the check named
  all four and the converge put them back. It did the same for `look.css` taken
  off the brand, the library set to a row and each flow layout tried below.
- **The flow pages.** The sign-in, join and second-factor pages, light and
  dark, wide and phone-sized, each drew the logo of its theme over the reef,
  with "PurpleCoral" after the flow's heading in the tab's title and "Powered
  by authentik" hidden. Nothing was refused on any of them. The sign-in page
  logged that conditional sign-in by passkey was not supported, this headless
  Chromium holding no authenticator.
- **Layouts.** The sign-in page was drawn stacked, `content_left`,
  `content_right` and `sidebar_right`, light and dark. The three others put the
  card to one side, the two content layouts beside an empty half of the page
  and `sidebar_right` in a panel the page's height, its card cut off at the
  page's edge. Stacked was kept, the card centred over the reef.
- **The user interface.** The library and the settings, light and dark, wide
  and phone-sized, drew in the glass with nothing refused, each application's
  icon inked in the palette. The library in a row, which `look.yaml` does not
  give it, drew as well, and the converge put the two columns back.
- **The admin interface.** Signed in, with the styles and with them cleared from
  the brand, its flows, applications, brands and system settings drew the same
  pixel for pixel, light and dark. Its list of users differed only in the times
  of the last sign-ins and the overview only in its live events. A user's own
  page differed only in its times and in its chart of sign-ins, which counted
  one more by then. Opened on the page's Credentials / Tokens tab, the user's
  consents drew the same pixel for pixel, light and dark, and the user's
  sessions differed only in their times, whose widths moved the columns holding
  them by less than a pixel. Every admin page carried the logo of its theme and
  "PurpleCoral" in its title.
- **The refused script.** As in §7bh, the applications page's documentation
  panel was refused script built from a string, styled and cleared alike, and
  the pages after it in the same document listed that refusal and no other.
- **Plants.** `validate.sh`'s checks of the look, run on copies of the files,
  refused each of 28 plants. They passed the files as they stand and a rule
  setting one of PatternFly's colours on the user interface's root. Planted:
  - rules outside the scopes it allows: on the admin interface's root element,
    in its shadow roots, under its dark scheme, on a component both interfaces
    draw and on one whose name only begins as a user interface's does
  - the credit's scope written with a child combinator
  - a background named by `%(theme)s`, from another site or as an image set
  - a file in the brand's folder that `look.yaml` does not name, a logo
    missing, the folder mounted elsewhere and a status page icon that no
    longer matches the brand's
  - a script, an `onload`, a link to another site, a `style` attribute and an
    entity in an SVG
  - a setting misspelt, a layout Authentik lacks and a feature given as a
    string
  - an application without an icon and an icon from another site
  - the sign-in flow without its condition, with a field more and with a layout
    Authentik lacks
  - a field more in the brand and the brand without its title
- **The heading kept.** The worker applies a blueprint as soon as its file is
  written, and looks over them all again when one is made anew, as a sync makes
  every file. A sync set a dozen applies and looks going, two at a time over
  about two minutes, in no set order. An apply of `require-mfa.yaml` or
  `sources.yaml` that ended after `look.yaml`'s put "Welcome to authentik!"
  back, and once `look.yaml`'s own apply failed on a deadlock in Postgres, run
  beside `sources.yaml`'s (`deadlock detected` in the worker's log of the task).
  The converge's first wait counted only the applies queued or taken, not those
  running, so it stopped while some still ran and said Authentik matched, and
  the next to end put the old heading back. Counting each apply until it ends,
  it waited from 10 left to none, named the failed apply and the heading,
  applied `look.yaml` and matched, and four minutes on the heading still read
  "Sign in". Given a sign-in button `sources.yaml` does not offer, the check
  named it and the converge applied `sources.yaml`, then `look.yaml`, and the
  heading held. With the wait cut to 20 seconds, the converge said the worker
  was still applying and to `make reload` again once it was done. Through one
  more sync it waited from 8 left to none while the old heading stood for nearly
  two minutes, until the worker's own apply of `look.yaml` ended last, and found
  Authentik matching. Six minutes on the heading still read "Sign in", and the
  check named only akadmin's missing second factor.
- **Found and fixed on the way.** `look.css` inked the library's icons through
  the part `card-header-icon`, which nothing carries at 2026.8.7, and now inks
  `ak-app-icon`'s own part, `icon`. In the dark scheme the user interface's
  secondary buttons kept PatternFly's blue, drawn from
  `--pf-global--primary-color--light-100` and `--dark-100`, which the palette
  now sets as well. And the converge's wait, which now lasts until each apply
  ends, and its apply of `look.yaml` after `sources.yaml` too, above.
- **§7bg corrected.** Its pairs of admin pages, said there to draw the same
  with the styles and without, were of sessions a recovery link opened, which
  Authentik draws without the brand's styles (`recovery/views.py`), so they
  showed nothing either way. §7bg now says so.
- Not run: in Firefox, Safari or a phone's own browser, with a screen reader,
  or with a system's settings for more contrast, less motion or less
  transparency. Gap 51 holds them.

## 7bj. The admin interface's help panels, a reef for each page and the display settings: what was run, 2026-12-03

The request was to "fix the issues" §7bi and its report left, among them the
admin interface's documentation panels, blank under `authentik-csp`, a long
name in the library broken within the word and the settings gap 51 names,
and to "add different backgrounds per page". 03-security.md, under
Authentik's look and the policy on Authentik's pages, says what was taken
and why, and decisions.md rows 37 and 45 record the choices. Run in §7bi's
box at Authentik 2026.8.7, with its stand-ins and test Traefik, the pages
drawn in Playwright's Chromium for pat, as there:

- **The admin interface's own policy.** Through the test Traefik,
  `/if/admin/` came back under `authentik-csp-admin`, and a flow's page,
  `/if/user/`, the API and the static files under `authentik-csp`. Signed in,
  the Applications page's guide drew beside the list, 2,391 characters of it,
  and the overview, flows, brands, users and blueprints pages, light and dark,
  reported no refusal.
- **Faults planted.** `make validate` refused each of these by name. On the
  policy: `authentik-files` put on `chain-identity-admin` or given the admin
  policy, the admin policy widened and CrowdSec dropped from its chain. On
  the route: widened to `/if/`, which sent a flow's page and `/if/user/` to
  it, or removed, which sent `/if/admin/` to Authentik's own router and left a
  monitor naming a router that was gone. On the reefs: a drawing in the
  brand's directory that `look.yaml` does not name, a reef it names that is
  not there, the settings' reef given from another site, the join flow's
  entry without its condition and a rule for the settings' reef without the
  user interface's scope.
- **A reef for each page.** After each of two syncs the converge found the
  sign-in's heading put back and `enrollment.yaml`'s last apply failed, the
  first time `look.yaml`'s as well. It applied both and matched. Read back, each
  flow held the reef `look.yaml` gives it, and the rest none. Signed out, the
  sign-in, join and welcome-back pages drew their own reefs, light and dark,
  wide and phone-sized, and the signed-out page its own. Signed in, the four
  security flows drew theirs, as did the library and the settings, and the
  explicit consent drew the onward reef. Going back to the library from the
  settings within the page brought the library's back. The implicit consent and
  an application's sign-out went on to the library at once, too soon to show
  theirs. Nothing was refused on any page.
- **The theme turned while open.** A flow's page puts the background its
  challenge names in the reef's place whenever the theme changes, and for a
  flow that names none that is Authentik's photograph, which the reef gave
  way to. Drawn from the page's root, the reef held: the sign-in and the
  source enrolment flow, which names none, kept theirs through the turn,
  light to dark and dark to light.
- **The library's names.** "changedetection.io" was wider than its tile's
  title and broke within the word. At 15 px, and given more of its tile's
  width, each of the 36 names drew on one line, none cut off, at a desktop's
  and a tablet's widths. At a phone's the library is a list.
- **Display settings.** Emulated in Chromium: less transparency made the
  cards and tiles opaque, and more contrast firmed the edges and inked the
  titles plainly. Less motion stilled the reef, the iris, the card's rise and
  the tiles. In forced colours the sign-in's card and fields had no edge and
  focus showed nothing, as the system drops shadows, and the library's names
  were smeared by their rings. Now the cards, fields, tiles and the settings'
  cards draw a border in the system's colour on its ground, focus takes the
  system's outline and the names drop their rings, in the white and the black
  contrast themes alike. Without these settings the library and the
  settings drew the same pixel for pixel as before.
- **A phone and the accessibility tree.** Emulated as a Pixel 7 by name, the
  sign-in, join, library and settings pages drew their reefs and glass,
  light and dark. In the tree the sign-in names its heading "Sign in", its
  field "Email or Username", its button "Log in", its list of languages and
  its logo, which Authentik names "authentik Logo". The join page names its
  five fields and its button. The library names a link to skip to its
  content, PurpleCoral, Settings and the admin interface. It names each group
  by its heading and each of its 36 applications twice: by a link, "Open" and
  the name, and by an image, the name and "Icon".
- **Left as Authentik draws them.** The sign-in carries three fields named
  only by their `autocomplete`, username, current-password and
  one-time-code, in a form of their own at the page's root, placed far off
  the page (`IdentificationStage.ts`). The keyboard stopped once on the flow
  inspector's closed drawer, a panel of no width at the page's right edge, which
  Chromium makes focusable as a box that scrolls. Tab went on from there to the
  first of the fields, which sent focus back to the name field before the key
  came up, so the probe, which read focus once each key had come up, took the
  fields for out of the keyboard's reach and Tab for leaving the page. §7bk read
  them again.
- Not run: in Firefox, Safari or a phone's own browser, none of which the
  sandbox holds, or with a screen reader speaking. Gap 51 holds them.

## 7bk. The flow inspector's closed drawer, the logo's name and the signing-out heading: what was run, 2026-12-03

The request was to "fix the issues" §7bj and its report left: the keyboard's
stop on the flow inspector's closed drawer and the signing-out page's heading,
"Default Invalidation Flow", and, as far as configuration allows, the flow
card's logo, named "authentik Logo", and the sign-in's three fields for password
managers. 03-security.md, under Authentik's look, says what was taken and why,
and decisions.md row 37 records the choices. Run in §7bi's box at Authentik
2026.8.7, with its stand-ins and test Traefik, the pages drawn in Playwright's
Chromium before the change and again after the converge that applied it, for pat
where signed in:

- **Applied.** After the sync, the converge found `sources.yaml`'s last apply
  failed, applied it and then `look.yaml`, and matched. The check then named
  only akadmin's missing second factor, as on any new install.
- **The closed drawer.** Before, Tab from the top of the sign-in stopped on the
  name field, "Log in" and the drawer's panel, of no width at the page's right
  edge, before it came round. After, the panel is hidden while the drawer is
  closed, and Tab stops on the name field and "Log in" alone. The accessibility
  tree leaves the hidden panel out as not visible, where with the rule
  overridden it holds the panel as a generic node. The sign-in drew the same
  pixel for pixel, light and dark.
- **The inspector still opens.** Offered by `?inspector=closed` and opened by
  its button, the panel drew 281 pixels wide with the inspector in it, and Tab
  reached the inspector's close button. Closed by that button, the panel slid
  out of sight. Before, Tab still stopped on the close button there. After, it
  stops on the name field and "Log in" alone. Opened by `?inspector` and by
  `?inspector=open`, the panel drew at once. One thing differed: the close
  button, which opens under the pointer where the toggle was, took its hover
  colour only once the pointer moved, where before it took it at once.
- **The logo's name.** Before, the tree named the flow card's logo "authentik
  Logo", from its `alt`. After, it names it PurpleCoral, light and dark, the
  logo drawn from `logo-light.svg` and `logo-dark.svg`, the very files the
  page's own image names in each theme. The sign-in drew the same pixel for
  pixel, light and dark: at 1280 by 900 before and after, and as a Pixel 7 with
  the rule and with it overridden.
- **The signing-out heading.** Before, the signing-out flow's title, which its
  page draws as the card's heading, was "Default Invalidation Flow". After the
  converge it was "Signing out", and pat, signed in and then signed out, saw the
  page draw "Signing out" over its reef before the sign-in came back. The tab
  read "PurpleCoral" alone on that page, before and after.
- **Put back.** With the title set back to "Default Invalidation Flow" in
  Authentik, as an upgrade that changed upstream's blueprint would set it, the
  check named the flow and both titles, and the converge applied `look.yaml` and
  matched. The check then named only akadmin's missing second factor.
- **Faults planted.** `validate.sh`'s check of the look, run on copies of the
  files, refused each of seven plants and passed the files as they stand. In
  `look.css`: an address on another site, a brand file other than the logo given
  as the light theme's logo, the dark theme's logo in single quotes, the two
  themes' logos swapped, the logo drawn under the name "authentik" and the
  drawer's rule without a flow's scope. In `look.yaml`: the signing-out flow
  given a blank title.
- **The helper fields read again.** The sign-in's three fields for password
  managers, `username`, `password` and `code`, sit in a form of their own at the
  page's root, each with a tab index of 0. Tab from "Log in" moved focus to the
  first as the key went down, and the field sent it back to the name field
  before the key came up. So Tab circles the form, the name field and "Log in",
  and the list of languages before them is reached by Shift+Tab. §7bj read focus
  only once each key had come up, so it took the fields for out of the
  keyboard's reach and Tab for leaving the page after the drawer, and now says
  so. The fields stay, for the reason gap 51 gives.
- Not run: in Firefox, Safari or a phone's own browser, none of which the
  sandbox holds, or with a screen reader speaking, so whether each browser names
  the logo PurpleCoral is not known. Gap 51 holds them.

## 7bl. The flow pages' spinner, the second factor's forms and the sources WireGuard takes: what was run, 2026-12-03

The request was to "fix the spinner", to "conduct a full audit of everything",
to "make sure that exposing services via wireguard is secure" and to "harden and
automate anything". This section holds the spinner, the second factor's forms
and WireGuard, and the audit is ../docs/estate-audit-2026-12-03.md.
03-security.md, under Authentik's look, and 02-networking.md, under what a peer
reaches, say what was taken and why, and decisions.md rows 37, 58, 61 and 110
record the choices.

The look ran in §7bi's box at Authentik 2026.8.7, with its stand-ins and test
Traefik, the pages drawn in Playwright's Chromium for pat, light and dark:

- **Applied.** The sync set the worker applying what had changed on disk, which
  put the sign-in's heading back to "Welcome to authentik!" and failed
  `look.yaml`'s own apply, as §7bi found applies side by side can. The converge
  named both and the brand's styles, applied `look.yaml` and matched. The check
  then named only akadmin's missing second factor, as on any new install.
- **The spinner.** Before, a flow's page turned its spinner in PatternFly's
  blue, `#06c`, light and dark: the one its HTML holds until the scripts arrive,
  and the executor's own while a stage loads. Both take it from
  `--pf-global--primary-color--100`, which PatternFly declares on the page's
  root for every component to inherit, and only the user interface's root
  element declared the palette's in its place. After, the flow executor declares
  it too, and both spinners turned in the palette's deep violet, rgb(78 30 147),
  on light and in its violet, rgb(124 77 214), on dark.
- **The second factor's forms.** Before, a code from an app and a passkey were
  asked for in Authentik's own drawing on the glass card, white fields and
  square blue buttons. The stage draws the form for the device chosen as an
  element of its own, `ak-stage-authenticator-validate-code` or
  `ak-stage-authenticator-validate-webauthn`, which does not carry the stage's
  part, so no rule scoped to the stage reached it. After, every selector
  `look.css` gives the stage's fields, labels, buttons, links and forms names
  the two forms beside it, 35 for each, and both wear the stage's wells and
  pills.
- **Every state, counted.** A probe walked every element of each page, through
  every shadow root, and counted each colour a visible one drew that matched
  PatternFly's blues as the page's root declares them, or was as blue, an OKLCH
  hue from 235 to 268 with a chroma over 0.06. It counted again with each
  control hovered, focused and pressed. Light and dark, the page before its
  scripts arrived and while the executor loaded, the name, password and code
  stages, a refused code, the offer of a passkey and the passkey's form waiting
  and failed drew none, over 4 to 6 controls each. The library and the settings
  drew six each, all on the header's logo link and its image, whose colour draws
  nothing, as before the change, over 62 to 76 controls.
- **A passkey.** pat enrolled one on Chromium's virtual authenticator and signed
  in again by name and password. With a passkey enrolled, Authentik 2026.8.7
  went straight to the passkey's form, with no list of devices to choose from.
  Waiting, it read "Authenticating...", and once an authenticator holding no key
  for the site had answered, "Authentication was cancelled or timed out", with a
  button to retry.
- **Two traps in the probe.** The reputation policy of §7bh turned the probe's
  own address away after its deliberate wrong codes, at a score of -5, as it is
  meant to, so each run cleared that score first. Chromium switches the virtual
  authenticator off for a page once any other DevTools session on that page
  detaches, so the probe saved the credential, restored it and shared one
  session for both.
- **Faults planted.** `validate.sh`'s check of the look, run on copies of the
  files, refused each of ten plants and passed the files as they stand: the code
  form's field dropped from its rule, the passkey form's primary button dropped,
  the code form dropped from a rule inside a media query, the flow executor's
  light and its dark colours each dropped, Duo offered in `require-mfa.yaml`, a
  factor it does not know offered, a longer element's name passed as a scope
  (`ak-interface-user-x`), a form element outside the scopes
  (`ak-stage-authenticator-validate-form`) and a near miss on a form's name.
- Not run: Firefox, Safari or a phone's own browser, which gap 51 holds, and
  Duo's form, which no blueprint offers.

WireGuard, read from wg-easy 15.5.0's bundle and migrations, taken from its
image as text, and run as far as this container allows:

- **What tells peers apart.** `input` and `forward` take any source in
  `${WG_SUBNET}` from `wg0`, so only WireGuard's allowed IPs keep one peer from
  sending as another. wg-easy writes an enabled peer's as its own /32 and its
  Server Allowed IPs (`generateServerPeer`), leaves a disabled peer out of
  `wg0.conf` (`#saveWireguardConfig`) and writes that file from its database as
  it starts, before `wg-quick up` (`WireGuard.Startup`). Restart Interface runs
  `wg-quick down` and `up` on the file as it stands (`WireGuard.Restart`), so it
  keeps a hand edit there, and the remedy the check gives is a restart of the
  container.
- **On a kernel.** The rendered ruleset, IPv6 drop included, loaded into network
  namespaces standing for the Pi and its neighbours, as in §7bh, with `wg0` a
  veth of that name, so no cryptokey routing: of 68 connections, 61 went as
  wanted, none did not and 7 did not run. A peer reached Traefik, AdGuard and
  the internet, and no LAN host, Squid, DMZ host, Authentik's server, the Pi's
  SSH, wg-easy's API or VM's application, and no peer reached another, either
  way round. A packet sent as a LAN address was dropped. One sent as another
  peer's address passed (W13), since nothing but WireGuard refuses it, which is
  what the new check of `wg0` holds. The ruleset before the change gave the same
  61, so the drop changes nothing for IPv4.
- **IPv6, not run.** This container's kernel has no IPv6, so the seven IPv6
  cases, a peer to a LAN host, the internet, the Pi's SSH, WireGuard's port and
  another peer, and the LAN to the Pi's SSH and to a peer, could not run. They
  are counted as not run, not as passed. `validate.sh` holds the drop instead,
  as written.
- **Faults planted in the firewall.** On copies of the template, `validate.sh`'s
  walk refused each of five plants and passed the template as it stands:
  `input`'s drop removed, `forward`'s moved below
  `ct state established,related accept`, `input`'s made an accept, `forward`'s
  on another interface and `input`'s moved below the jump to `standby_vrrp`.
- **The check of `wg0`, on stand-ins.** `wg-easy-config.sh --check` ran against
  a database built from 15.5.0's own migrations and a stand-in `podman`
  answering `wg show`'s three reads, in 11 cases. A peer given another peer's
  address on `wg0` failed it, named as inside `WG_SUBNET`, and with
  `WG_ADMIN_SUBNET` over that address, as reaching the administrators' range. A
  peer given an IPv6 range or a LAN range on `wg0` failed it too. A source given
  and missing, and an enabled peer `wg0` lacked, were noted with the restart.
  Peers idle 100 days, and one made in January with no handshake since, were
  named, and one made that day with none was not. Reads that failed were noted
  as unverified, never passed. An IPv6 range in Server Allowed IPs, given and
  held, was noted as carrying nothing, and no peers at all and the clean case
  passed.
- **Two reads kept as they are.** wg-easy's per-client firewall, off here, adds
  rules to iptables' `FORWARD` that drop. A drop in any base chain at a hook is
  final, so it can narrow what `gateway.nft` grants and never widen it.
  CrowdSec's engine whitelist holds `${WG_SUBNET}`, so a peer is never banned,
  which trusts a key as the LAN is trusted. It is kept, since a key is the
  credential and a ban would cut the household's own devices off while away, and
  the audit records it as a risk accepted.
- **Dead code.** `wg-easy-config.sh` exits unless run as root, so its fallbacks
  to `sudo` never ran, and `sudo` would have dropped the new reads' variables
  besides. They are gone, and the 11 cases gave the same output before and
  after.
- Not run: on the Pi, with a real peer and its keys, and any IPv6 at all, for
  want of it in this kernel.

## 7bm. The estate audited, and its workflows, Renovate and the VMs' `.env` held: what was run, 2026-12-03

§7bl holds the spinner, the second factor's forms and WireGuard. This section
holds the rest of the audit, ../docs/estate-audit-2026-12-03.md, read from the
files, the stacks' models and GitHub's API, and run on copies of the tree:

- **The workflows.** Before, `ci.yml`'s two checkouts and `images.yml`'s two
  left the job's token in `.git/config`, and `ci.yml` put `${{ matrix.run }}` in
  a script. After, every checkout sets `persist-credentials: false` and the
  value reaches the script through `env:`. `tools/estate.py workflows`, new,
  reads the three workflows line by line, since the tool reads YAML without a
  library. On copies of the workflows it refused each of 13 plants, naming the
  line: a checkout without `persist-credentials`, one told `true`, an action
  pinned by tag, one pinned by a short SHA, an image without its digest, the top
  granting `contents: write`, the top granting `write-all`, no `permissions:` at
  the top, `pull_request_target`, `workflow_run`, `${{ }}` in a block script,
  `${{ }}` in a one-line script and a checkout step that names itself before its
  `uses:` and keeps its token. It passed the workflows as they stand, and that
  last step with `persist-credentials: false`, which a first draft of the check
  refused, having measured the step from the wrong column.
- **Renovate.** Renovate's records, item 12: nine plants refused, and the files
  as they stand and a wait of a week passed.
- **The VMs' `.env`.** Each VM's records: through
  `../tests/validate.sh media apps personal`, every fixture passed at mode 600
  and failed at 644, 640 and 604.
- **The containers**, from
  `../tools/quadlet.py config <dir> --format json --profile '*'` for each
  directory: 79 services, 21 on the Pi, 2 on the standby, 28 on the media VM, 7
  on the apps VM, 20 on the personal VM and 1 on Renovate's. None is
  privileged, and all 79 carry `no-new-privileges` and a PID limit. Of them, 76
  are pinned by digest or built here, and the other three, `inbox-zero-kv`,
  `inbox-zero-relay` and `up-fetch`, run an image their stack builds.
  Sixty-two drop every capability and fifteen `NET_RAW`. wg-easy and gluetun
  drop none. Across all 79, 43 have a read-only root and 56 a health check, and
  one, the standby's AdGuard, has a memory limit. Podman's API socket is
  mounted, read-only, by the Pi's three socket proxies and the media VM's one.
- **Secrets.** Every `Authorization` the scripts send was read: each is set on
  Python's own request, given to curl on standard input (`-H @-`) or written to
  a curl configuration file. No secret is on a command line.
- **GitHub's rulesets**, read through the API: `protect-default` on the default
  branch, `dev`, and `protect-main` on `main`, both active. Each refuses a
  deletion and a force-push and asks for a pull request, with no approval and no
  required check. Each lets the administrator role past always. `protect-main`
  also refuses the branch's creation. The Actions settings, the secrets' names
  and the environments could not be read from where the audit ran.
- Not run: on any host or against GitHub with Renovate's token.
