#!/usr/bin/env bash
# Converges Authentik on the blueprints in config/static/authentik/blueprints.
#
# The worker applies a blueprint when it first finds it and, within the hour,
# after the file changes; at no other time. What the blueprints read from its
# environment - DOMAIN, in every forward-auth host and in the outpost's
# sign-in address, and JELLYFIN_OIDC_CLIENT_SECRET - is invisible to that, and
# an edit in Authentik's UI stands until the file next changes. So this reads
# Authentik back, compares it with what the blueprints declare as they
# resolve against .env, and applies only the blueprints that differ.
#
# The comparison covers what decides who reaches what: every forward-auth
# provider, its host, its application and exactly its bindings; the embedded
# outpost's providers and sign-in address; the three groups; Jellyfin's client,
# its secret compared by hash; the invitation flow; and the second factor.
# Membership of the groups is Authentik's to keep, and is not compared.
#
# Upstream, every save of a provider an outpost serves rebuilds that outpost's
# permissions for all of its providers, and queues the worker a task that
# rebuilds them again. Applying access.yaml as it stands saves each provider
# twice: minutes of rebuilds, and at 2026.8.3 the queued ones deadlocked
# against the apply's own transaction (observed). So the embedded outpost's
# providers are detached inside that transaction first and reattached by
# access.yaml itself: nothing outside it ever sees the outpost empty, and
# thirty-two rebuilds become one. On a first start this waits for the worker
# to finish its own pass over the blueprints before comparing, rather than
# racing it.
#
#   (none)      apply the blueprints Authentik differs from
#   --force     apply all of them whether or not it differs
#   --check     compare only, and change nothing; what make smoke runs.
#               Exits 1 when Authentik differs, 2 when it could not be read
#   --expected  print what the blueprints declare, as JSON, without Docker;
#               what validate.sh reads
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
load_env "${ROOT}/.env"
require_pyyaml "$(basename "$0")" || exit 2

# Dependency order: enrollment binds the stage require-mfa sets.
BLUEPRINTS=(require-mfa.yaml access.yaml enrollment.yaml)
BLUEPRINT_DIR="${ROOT}/config/static/authentik/blueprints"
READY_TIMEOUT="${READY_TIMEOUT:-3600}"
STALL_TIMEOUT="${STALL_TIMEOUT:-600}"
SETTLE_TIMEOUT="${SETTLE_TIMEOUT:-300}"

MODE=converge
case "${1:-}" in
  "") ;;
  --force) MODE=force ;;
  --check) MODE=check ;;
  --expected) MODE=expected ;;
  *) echo "Usage: $0 [--force | --check | --expected]" >&2; exit 1 ;;
esac

# What the blueprints declare, and how Authentik differs from it. Only the
# tags these files use are understood, and each only as far as the comparison
# needs: a !Find stays a lookup, a !KeyOf becomes the name of its entry.
DECLARED_PY="$(cat <<'PY'
import hashlib, json, os, sys
import yaml

ENV = {"GATEWAY_DOMAIN": os.environ.get("DOMAIN", ""),
       "JELLYFIN_OIDC_CLIENT_SECRET": os.environ.get("JELLYFIN_OIDC_CLIENT_SECRET", "")}


class Tag:
    def __init__(self, kind, value):
        self.kind, self.value = kind, value


class Loader(yaml.SafeLoader):
    pass


def tagged(loader, suffix, node):
    if isinstance(node, yaml.SequenceNode):
        return Tag(suffix, loader.construct_sequence(node, deep=True))
    return Tag(suffix, loader.construct_scalar(node))


Loader.add_multi_constructor("!", tagged)


def resolve(value, context):
    if isinstance(value, Tag):
        if value.kind == "Format":
            parts = [resolve(v, context) for v in value.value]
            return parts[0] % tuple(parts[1:])
        if value.kind == "Context":
            return resolve(context.get(value.value), context)
        if value.kind == "Env":
            key, default = (value.value, None) if isinstance(value.value, str) else value.value[:2]
            return ENV.get(key) or default
        if value.kind == "KeyOf":
            return ("ref", value.value)
        if value.kind == "Find":
            return ("find", value.value[0], value.value[1][0], resolve(value.value[1][1], context))
        return ("tag", value.kind)
    if isinstance(value, list):
        return [resolve(v, context) for v in value]
    if isinstance(value, dict):
        return {k: resolve(v, context) for k, v in value.items()}
    return value


def load(name):
    with open(os.path.join(os.environ["BLUEPRINT_DIR"], name)) as f:
        doc = yaml.load(f, Loader=Loader) or {}
    context = doc.get("context") or {}
    raw = doc.get("entries") or []
    if isinstance(raw, dict):
        raw = [e for section in raw.values() for e in (section or [])]
    return [{"model": e.get("model"), "id": e.get("id"),
             "identifiers": resolve(e.get("identifiers") or {}, context),
             "attrs": resolve(e.get("attrs") or {}, context)} for e in raw]


def label(value, by_id):
    if isinstance(value, tuple) and value[0] == "ref":
        ident = by_id[value[1]]["identifiers"]
        return ident.get("name") or ident.get("slug")
    if isinstance(value, tuple) and value[0] == "find":
        return value[3]
    return value


def bindings(entries, by_id, target_id):
    return sorted("group:%s" % label(e["identifiers"].get("group"), by_id) for e in entries
                  if e["model"] == "authentik_policies.policybinding"
                  and e["identifiers"].get("target") == ("ref", target_id))


def declared():
    access = load("access.yaml")
    by_id = {e["id"]: e for e in access if e["id"]}
    apps = {e["attrs"]["provider"][1]: e for e in access
            if e["model"] == "authentik_core.application" and isinstance(e["attrs"].get("provider"), tuple)}
    state = {"forward_auth": {}, "groups": [], "outpost": None, "oidc": None}
    for e in access:
        model, ident, attrs = e["model"], e["identifiers"], e["attrs"]
        app = apps.get(e["id"])
        if model == "authentik_core.group":
            state["groups"].append(ident["name"])
        elif model == "authentik_providers_proxy.proxyprovider":
            state["forward_auth"][ident["name"]] = {
                "external_host": attrs.get("external_host"), "mode": attrs.get("mode"),
                "intercept_header_auth": attrs.get("intercept_header_auth", True),
                "app": app["identifiers"]["slug"] if app else None,
                "bindings": bindings(access, by_id, app["id"]) if app else []}
        elif model == "authentik_outposts.outpost":
            state["outpost"] = {
                "authentik_host": (attrs.get("config") or {}).get("authentik_host", ""),
                "providers": sorted(label(p, by_id) for p in attrs.get("providers") or [])}
        elif model == "authentik_providers_oauth2.oauth2provider":
            state["oidc"] = {
                "name": ident["name"], "client_id": attrs.get("client_id"),
                "client_type": attrs.get("client_type"),
                "secret_sha256": hashlib.sha256((attrs.get("client_secret") or "").encode()).hexdigest(),
                "grant_types": sorted(attrs.get("grant_types") or []),
                "redirect_uris": sorted("%s %s" % (r["matching_mode"], r["url"])
                                        for r in attrs.get("redirect_uris") or []),
                "signing_key": label(attrs.get("signing_key"), by_id),
                "scopes": sorted(label(m, by_id).rsplit("-", 1)[-1] for m in attrs.get("property_mappings") or []),
                "app": app["identifiers"]["slug"] if app else None,
                "bindings": bindings(access, by_id, app["id"]) if app else []}
    state["groups"].sort()

    enrol = load("enrollment.yaml")
    by_id = {e["id"]: e for e in enrol if e["id"]}
    first = lambda model: next(e for e in enrol if e["model"] == model)
    flow, invitation = first("authentik_flows.flow"), first("authentik_stages_invitation.invitationstage")
    write, prompt = first("authentik_stages_user_write.userwritestage"), first("authentik_stages_prompt.promptstage")
    stages = sorted((e["identifiers"]["order"], label(e["identifiers"]["stage"], by_id))
                    for e in enrol if e["model"] == "authentik_flows.flowstagebinding")
    state["enrollment"] = {
        "slug": flow["identifiers"]["slug"], "designation": flow["attrs"].get("designation"),
        "authentication": flow["attrs"].get("authentication"),
        "invitation_stage": invitation["identifiers"]["name"],
        "login_stage": first("authentik_stages_user_login.userloginstage")["identifiers"]["name"],
        "stages": ["%d %s" % s for s in stages],
        "without_invitation": invitation["attrs"].get("continue_flow_without_invitation", False),
        "group": label(write["attrs"].get("create_users_group"), by_id),
        "user_type": write["attrs"].get("user_type"),
        "creation": write["attrs"].get("user_creation_mode"),
        "password_policies": sorted(label(p, by_id) for p in prompt["attrs"].get("validation_policies") or [])}

    mfa = next(e for e in load("require-mfa.yaml")
               if e["model"] == "authentik_stages_authenticator_validate.authenticatorvalidatestage")
    state["mfa"] = {
        "name": mfa["identifiers"]["name"],
        "not_configured_action": mfa["attrs"].get("not_configured_action"),
        "device_classes": sorted(mfa["attrs"].get("device_classes") or []),
        "configuration_stages": sorted(label(s, {}) for s in mfa["attrs"].get("configuration_stages") or [])}
    return state


def compare(want, have):
    """Each difference, as (the blueprint that declares it, what it means)."""
    out = []
    for name, w in sorted(want["forward_auth"].items()):
        h, app = have["forward_auth"].get(name), w["app"] or name
        if not h:
            out.append(("access.yaml", "no forward-auth provider %s: %s answers 404" % (name, w["external_host"])))
            continue
        if h["external_host"] != w["external_host"]:
            out.append(("access.yaml", "%s answers for %s, not %s" % (name, h["external_host"], w["external_host"])))
        if h["mode"] != w["mode"]:
            out.append(("access.yaml", "%s is in mode %s, not %s" % (name, h["mode"], w["mode"])))
        if h["intercept_header_auth"] != w["intercept_header_auth"]:
            out.append(("access.yaml", "%s takes an Authorization header as credentials, which passes "
                                       "without the second factor" % name))
        if h["app"] != w["app"]:
            out.append(("access.yaml", "%s belongs to application %s, not %s" % (name, h["app"], w["app"])))
        if w["bindings"] and not h["bindings"]:
            out.append(("access.yaml", "%s has no binding: anyone who can sign in reaches it" % app))
            continue
        for extra in sorted(set(h["bindings"]) - set(w["bindings"])):
            out.append(("access.yaml", "%s also admits %s, which no blueprint declares; remove that binding "
                                       "in Authentik, since an apply adds bindings and never removes one" % (app, extra)))
        for missing in sorted(set(w["bindings"]) - set(h["bindings"])):
            out.append(("access.yaml", "%s lacks its %s binding" % (app, missing)))
    for name in sorted(set(want["groups"]) - set(have["groups"])):
        out.append(("access.yaml", "group %s does not exist" % name))
    wo, ho = want["outpost"], have["outpost"]
    if not ho:
        out.append(("access.yaml", "there is no embedded outpost, so every forward-auth route answers 404"))
    else:
        if ho["authentik_host"] != wo["authentik_host"]:
            out.append(("access.yaml", "the embedded outpost signs browsers in at %r, not %s"
                        % (ho["authentik_host"], wo["authentik_host"])))
        for name in sorted(set(wo["providers"]) - set(ho["providers"])):
            out.append(("access.yaml", "the embedded outpost does not serve %s: its route answers 404" % name))
        for name in sorted(set(ho["providers"]) - set(wo["providers"])):
            out.append(("access.yaml", "the embedded outpost also serves %s, which no blueprint declares" % name))
    wj, hj = want["oidc"], have["oidc"]
    if not hj:
        out.append(("access.yaml", "there is no %s OpenID provider, so Jellyfin's sign-in fails" % wj["name"]))
    else:
        for key, what in (("client_id", "client ID"), ("client_type", "client type"),
                          ("grant_types", "grant types"), ("redirect_uris", "redirect URIs"),
                          ("signing_key", "signing key"), ("scopes", "scopes"), ("app", "application")):
            if hj[key] != wj[key]:
                out.append(("access.yaml", "%s's %s is %s, not %s" % (wj["name"], what, hj[key], wj[key])))
        if hj["secret_sha256"] != wj["secret_sha256"]:
            out.append(("access.yaml", "%s's client secret is not JELLYFIN_OIDC_CLIENT_SECRET" % wj["name"]))
        if hj["bindings"] != wj["bindings"]:
            out.append(("access.yaml", "%s admits %s, not %s" % (
                wj["name"], ", ".join(hj["bindings"]) or "anyone who can sign in", ", ".join(wj["bindings"]))))
    we, he = want["enrollment"], have["enrollment"]
    if not he:
        out.append(("enrollment.yaml", "there is no %s flow, so make invite has nothing to invite to" % we["slug"]))
    else:
        if he["without_invitation"]:
            out.append(("enrollment.yaml", "%s continues without an invitation: anyone can make an account"
                        % we["slug"]))
        for key in ("designation", "authentication", "stages", "group", "user_type", "creation",
                    "password_policies"):
            if he[key] != we[key]:
                out.append(("enrollment.yaml", "%s's %s is %s, not %s"
                            % (we["slug"], key.replace("_", " "), he[key], we[key])))
    wm, hm = want["mfa"], have["mfa"]
    if not hm:
        out.append(("require-mfa.yaml", "there is no %s stage: the default flow was replaced" % wm["name"]))
    else:
        if hm["not_configured_action"] != wm["not_configured_action"]:
            out.append(("require-mfa.yaml", "the MFA stage says %r, not %r: a login with no second factor "
                        "gets through" % (hm["not_configured_action"], wm["not_configured_action"])))
        for key in ("device_classes", "configuration_stages"):
            if hm[key] != wm[key]:
                out.append(("require-mfa.yaml", "the MFA stage's %s are %s, not %s"
                            % (key.replace("_", " "), hm[key], wm[key])))
    return out


if sys.argv[1] == "declared":
    print(json.dumps(declared(), indent=2, sort_keys=True))
else:
    drift = compare(declared(), json.loads(open(sys.argv[2]).read()))
    print("\n".join("%s\t%s" % d for d in drift))
PY
)"

# What Authentik holds, in the same shape. Runs in the worker.
LIVE_PY="$(cat <<'PY'
import hashlib, json
from authentik.blueprints.models import BlueprintInstance
from authentik.core.models import Application, Group
from authentik.crypto.models import CertificateKeyPair
from authentik.flows.models import Flow, FlowStageBinding
from authentik.outposts.models import Outpost
from authentik.policies.models import PolicyBinding
from authentik.providers.oauth2.models import OAuth2Provider
from authentik.providers.proxy.models import ProxyProvider
from authentik.stages.authenticator_validate.models import AuthenticatorValidateStage
from authentik.stages.invitation.models import InvitationStage
from authentik.stages.prompt.models import PromptStage
from authentik.stages.user_write.models import UserWriteStage


def bindings(target):
    out = []
    for b in PolicyBinding.objects.filter(target=target, enabled=True):
        if b.group_id:
            item = "group:" + b.group.name
        elif b.user_id:
            item = "user:" + b.user.username
        else:
            item = "policy:" + b.policy.name
        out.append(("!" if b.negate else "") + item)
    return sorted(out)


embedded = Outpost.objects.filter(managed="goauthentik.io/outposts/embedded").first()
state = {
    "ready": bool(embedded) and CertificateKeyPair.objects.filter(name="authentik Self-signed Certificate").exists(),
    "unapplied": BlueprintInstance.objects.filter(enabled=True, status="unknown").count(),
    "groups": sorted(Group.objects.filter(name__in=["gateway-admins", "jellyfin-users", "jellyfin-admins"])
                     .values_list("name", flat=True)),
    "outpost": {"authentik_host": embedded.config.authentik_host,
                "providers": sorted(p.name for p in embedded.providers.all())} if embedded else None,
    "forward_auth": {}, "oidc": None, "enrollment": None, "mfa": None,
}
for p in ProxyProvider.objects.all():
    app = Application.objects.filter(provider=p).first()
    state["forward_auth"][p.name] = {
        "external_host": p.external_host, "mode": p.mode, "intercept_header_auth": p.intercept_header_auth,
        "app": app.slug if app else None, "bindings": bindings(app) if app else []}
j = OAuth2Provider.objects.filter(name="Jellyfin").first()
if j:
    app = Application.objects.filter(provider=j).first()
    state["oidc"] = {
        "name": j.name, "client_id": j.client_id, "client_type": j.client_type,
        "secret_sha256": hashlib.sha256(j.client_secret.encode()).hexdigest(),
        "grant_types": sorted(j.grant_types),
        "redirect_uris": sorted("%s %s" % (r.matching_mode, r.url) for r in j.redirect_uris),
        "signing_key": j.signing_key.name if j.signing_key else None,
        "scopes": sorted((m.managed or "").rsplit("-", 1)[-1] for m in j.property_mappings.all()),
        "app": app.slug if app else None, "bindings": bindings(app) if app else []}
flow = Flow.objects.filter(slug="household-enrollment").first()
if flow:
    bound = list(FlowStageBinding.objects.filter(target=flow).order_by("order").select_related("stage"))
    pks = [b.stage.pk for b in bound]
    invitation = InvitationStage.objects.filter(pk__in=pks).first()
    write = UserWriteStage.objects.filter(pk__in=pks).first()
    prompt = PromptStage.objects.filter(pk__in=pks).first()
    state["enrollment"] = {
        "designation": flow.designation, "authentication": flow.authentication,
        "stages": ["%d %s" % (b.order, b.stage.name) for b in bound],
        "without_invitation": invitation.continue_flow_without_invitation if invitation else None,
        "group": write.create_users_group.name if write and write.create_users_group else None,
        "user_type": write.user_type if write else None,
        "creation": write.user_creation_mode if write else None,
        "password_policies": sorted(p.name for p in prompt.validation_policies.all()) if prompt else []}
mfa = AuthenticatorValidateStage.objects.filter(name="default-authentication-mfa-validation").first()
if mfa:
    state["mfa"] = {
        "name": mfa.name, "not_configured_action": mfa.not_configured_action,
        "device_classes": sorted(mfa.device_classes),
        "configuration_stages": sorted(s.name for s in mfa.configuration_stages.all())}
print("STATE=" + json.dumps(state))
PY
)"

# The apply, as the worker's own task does it, so each instance records the
# hash it applied and the worker's hourly discovery does not apply it again.
APPLY_PY="$(cat <<'PY'
import os
from dataclasses import asdict
from hashlib import sha512
from django.db import transaction
from django.utils.timezone import now
from authentik.blueprints.models import BlueprintInstance, BlueprintInstanceStatus
from authentik.blueprints.v1.importer import Importer
from authentik.events.logs import capture_logs
from authentik.outposts.models import Outpost


class Refused(Exception):
    pass


for path in os.environ["BLUEPRINTS"].split():
    instance = BlueprintInstance.objects.filter(path=path).first() or BlueprintInstance(
        path=path, context={}, enabled=True, managed_models=[], metadata={})
    content = instance.retrieve()
    importer = Importer.from_string(content, instance.context)
    meta = importer.blueprint.metadata
    if meta:
        instance.metadata = asdict(meta)
    if not instance.pk:
        instance.name = meta.name if meta else path
    applied = False
    with capture_logs() as logs:
        try:
            with transaction.atomic():
                if path.endswith("/access.yaml"):
                    for outpost in Outpost.objects.filter(managed="goauthentik.io/outposts/embedded"):
                        outpost.providers.clear()
                applied = importer.apply()
                if not applied:
                    raise Refused()
        except Refused:
            pass
    if not applied:
        instance.status = BlueprintInstanceStatus.ERROR
        instance.save()
        print("REFUSED=%s" % path)
        for log in logs:
            if log.log_level in ("warning", "error"):
                print("REASON=%s %s" % (log.event, log.attributes.get("error", "")))
        break
    instance.status = BlueprintInstanceStatus.SUCCESSFUL
    instance.last_applied_hash = sha512(content.encode()).hexdigest()
    instance.last_applied = now()
    instance.save()
    print("APPLIED=%s" % path)
PY
)"

declared_py() { BLUEPRINT_DIR="${BLUEPRINT_DIR}" python3 -c "${DECLARED_PY}" "$@"; }

# Writes Authentik's state to $1, and what ak shell said on stderr to $1.err;
# fails when the worker cannot be asked, which is also what it does while
# Authentik migrates on its first start.
#
# Bounded twice. Against a database that accepts and never answers, ak shell
# waits for ever, and so would the wait below and every make smoke; the outer
# timeout frees this script, the inner one ends ak shell itself, which a
# killed docker client leaves running in the worker. stdin is /dev/null
# because timeout puts its command outside the terminal's foreground group,
# and docker compose exec reads stdin: from a terminal it is stopped by
# SIGTTIN until killed, so every probe would last its whole bound.
# The subshell keeps bash's own report of a killed probe off the terminal.
live_state() {
  ( timeout -k 10 200 docker compose exec -T authentik-worker timeout -k 5 180 ak shell -c "${LIVE_PY}" \
      </dev/null 2>"$1.err" | sed -n 's/^STATE=//p' | tail -n1 > "$1" ) 2>/dev/null
  [[ -s "$1" ]]
}

if [[ ${MODE} == expected ]]; then
  declared_py declared
  exit $?
fi

state="$(mktemp)"
trap 'rm -f "${state}" "${state}.err"' EXIT

# What the last failed read ended with: the exception a traceback names, not
# the JSON log lines before it or the caret under Postgres's quoted query.
unread() {
  local last
  last="$(grep -E '^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception|Exit)[A-Za-z0-9_]*: ' "${state}.err" 2>/dev/null | tail -n1)"
  [[ -n "${last}" ]] ||
    last="$(grep -v -e '^[[:space:]]*$' -e '^[[:space:]]*{' -e '^[[:space:]^~]*$' "${state}.err" 2>/dev/null | tail -n1)"
  echo "${last:-no error was printed}" | cut -c1-240
}

if [[ ${MODE} == check ]]; then
  live_state "${state}" || { echo "could not read Authentik: $(unread)"; exit 2; }
  drift="$(declared_py compare "${state}")" || { echo "could not compare Authentik with the blueprints"; exit 2; }
  [[ -z "${drift}" ]] && exit 0
  cut -f2- <<<"${drift}"
  exit 1
fi

# The embedded outpost and the signing key are created as Authentik starts,
# after its migrations, and access.yaml names both. How long that takes is the
# hardware's business: a first start runs some 780 migrations, about two
# minutes on a desktop and several times that on a Pi 4. So this waits while
# Authentik's containers run and it makes progress, says how far it has got,
# and stops at the first sign it will not arrive: a container gone, exited or
# restarting over and over, or nothing moving for STALL_TIMEOUT seconds.
# READY_TIMEOUT only bounds the whole.
AUTHENTIK_SERVICES=(authentik-postgres authentik-server authentik-worker)

# "<status> <restarts>" of a service's container, or "absent".
container_state() {
  local id
  id="$(docker compose ps -a -q "$1" 2>/dev/null | head -n1)"
  [[ -n "${id}" ]] && docker inspect -f '{{.State.Status}} {{.RestartCount}}' "${id}" 2>/dev/null || echo absent
}

# Migrations applied so far; empty until Postgres answers and the table exists.
migrations() {
  ( timeout -k 10 30 docker compose exec -T -e PGCONNECT_TIMEOUT=10 authentik-postgres \
      psql -U authentik -d authentik -tAc 'select count(*) from django_migrations' </dev/null |
      tr -d '[:space:]' ) 2>/dev/null
}

# Says why, with what each named service last logged, and stops. Authentik
# logs JSON, read here as "level: event" with repeats counted. Its lines at
# error level, and the plain ones a traceback or a refused command prints, say
# more than the latest few; failing those, the latest few.
LOG_PY="$(cat <<'PY'
import json, sys
lines = []
for raw in sys.stdin.read().splitlines():
    try:
        d = json.loads(raw)
        level, text = str(d.get("level", "")), "%s: %s" % (d.get("level", "?"), d.get("event", raw))
    except ValueError:
        level, text = "plain", raw
    if not text.strip():
        continue
    if lines and lines[-1][1] == text:
        lines[-1][2] += 1
    else:
        lines.append([level, text, 1])
telling = [l for l in lines if l[0] in ("error", "critical", "plain")]
for level, text, n in (telling or lines)[-6:]:
    print(text if n == 1 else "%s (x%d)" % (text, n))
PY
)"
minutes() { local n=$(( ($1 + 59) / 60 )); (( n == 1 )) && echo "1 minute" || echo "${n} minutes"; }

gave_up() {
  local svc
  echo "    Authentik will not finish starting: $1" >&2
  for svc in "${@:2}"; do
    echo "    from docker compose logs ${svc}:" >&2
    docker compose logs --no-log-prefix --tail 300 "${svc}" 2>&1 | python3 -c "${LOG_PY}" | sed 's/^/      /' >&2
  done
  exit 1
}

declare -A restarted
for svc in "${AUTHENTIK_SERVICES[@]}"; do
  read -r _ count <<<"$(container_state "${svc}")"
  restarted[${svc}]="${count:-0}"
done
# Wall-clock time, not a count of sleeps: asking Authentik takes seconds
# of its own on a Pi.
began=${SECONDS}
moved=${SECONDS}
said=$(( SECONDS - 60 ))
seen=""
reported=""
until live_state "${state}" && grep -q '"ready": true' "${state}"; do
  for svc in "${AUTHENTIK_SERVICES[@]}"; do
    read -r status count <<<"$(container_state "${svc}")"
    case "${status}" in
      absent) gave_up "${svc} has no container; docker compose up -d starts it" ;;
      created) gave_up "${svc} was created and never started; docker compose up -d starts it" ;;
      exited|dead) gave_up "${svc} has stopped" "${svc}" ;;
    esac
    if (( count - ${restarted[${svc}]} >= 2 )); then
      gave_up "${svc} has restarted $(( count - ${restarted[${svc}]} )) times while starting" "${svc}"
    fi
  done
  applied="$(migrations)"
  now="${applied}|$(cat "${state}" 2>/dev/null)"
  if [[ "${now}" != "${seen}" ]]; then
    seen="${now}"
    moved=${SECONDS}
  fi
  waited=$(( SECONDS - began ))
  if (( SECONDS - said >= 60 )); then
    if [[ -z "${applied}" ]]; then
      echo "    waiting for Authentik to start ($(( waited / 60 ))m): its database is not answering yet"
    elif [[ ! -s "${state}" && "${applied}" != "${reported:-}" ]]; then
      echo "    waiting for Authentik to start ($(( waited / 60 ))m): ${applied} migrations applied"
    elif [[ ! -s "${state}" ]]; then
      echo "    waiting for Authentik to start ($(( waited / 60 ))m): ${applied} migrations applied, and reading it says: $(unread)"
    else
      echo "    waiting for Authentik to start ($(( waited / 60 ))m): migrated, making its embedded outpost and signing key"
    fi
    said=${SECONDS}
    reported="${applied}"
  fi
  if (( SECONDS - moved >= STALL_TIMEOUT )); then
    gave_up "nothing has moved for $(minutes "${STALL_TIMEOUT}"), with ${applied:-no} migrations applied; reading it: $(unread)" \
      authentik-server authentik-worker
  fi
  if (( waited >= READY_TIMEOUT )); then
    gave_up "it is still not ready after $(minutes "${READY_TIMEOUT}")" authentik-server authentik-worker
  fi
  sleep 10
done

# A first start queues every blueprint at once. Applying over that pass would
# race it, so its end is waited for - but not forever, since a queued apply
# the worker lost waits for the next hourly discovery.
unapplied() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["unapplied"])' "${state}"; }
settling=${SECONDS}
left=""
while (( $(unapplied) > 0 && SECONDS - settling < SETTLE_TIMEOUT )); do
  if [[ "$(unapplied)" != "${left}" ]]; then
    left="$(unapplied)"
    echo "    waiting for the worker's own first pass over the blueprints (${left} left)"
  fi
  sleep 10
  live_state "${state}" || break
done

drift="$(declared_py compare "${state}")" || { echo "    could not compare Authentik with the blueprints" >&2; exit 1; }
if [[ -n "${drift}" ]]; then
  echo "    Authentik differs from the blueprints:"
  cut -f2- <<<"${drift}" | sed 's/^/      /'
elif [[ ${MODE} != force ]]; then
  echo "    Authentik already matches the blueprints"
  exit 0
fi

paths=()
for bp in "${BLUEPRINTS[@]}"; do
  if [[ ${MODE} == force ]] || cut -f1 <<<"${drift}" | grep -qx "${bp}"; then
    paths+=("custom/${bp}")
  fi
done

# Refused means rolled back whole. A deadlock with a task the worker happened
# to be running is the one refusal worth a second attempt.
# On a Pi an apply takes minutes, so it runs aside and is said to be running
# each minute; on stderr, since the result is read from stdout.
apply() {
  local out began=${SECONDS} said=${SECONDS} pid rc
  out="$(mktemp)"
  docker compose exec -T -e BLUEPRINTS="${paths[*]}" authentik-worker \
    ak shell -c "${APPLY_PY}" </dev/null 2>/dev/null | grep -E '^(APPLIED|REFUSED|REASON)=' > "${out}" &
  pid=$!
  while kill -0 "${pid}" 2>/dev/null; do
    sleep 2
    if (( SECONDS - said >= 60 )); then
      echo "    still applying ($(( (SECONDS - began) / 60 ))m)" >&2
      said=${SECONDS}
    fi
  done
  wait "${pid}"
  rc=$?
  cat "${out}"
  rm -f "${out}"
  return "${rc}"
}
echo "    applying ${paths[*]#custom/}"
result="$(apply)"
if grep -q '^REFUSED=' <<<"${result}" && grep -qi 'deadlock' <<<"${result}"; then
  echo "    a worker task held the same rows; applying again"
  result="$(apply)"
fi
sed -n 's/^APPLIED=custom\//      applied /p' <<<"${result}"
if grep -q '^REFUSED=' <<<"${result}"; then
  echo "    Authentik refused $(sed -n 's/^REFUSED=custom\///p' <<<"${result}"), and kept what it had:" >&2
  sed -n 's/^REASON=/      /p' <<<"${result}" >&2
  exit 1
fi
if ! grep -q '^APPLIED=' <<<"${result}"; then
  echo "    the apply did not run: docker compose exec authentik-worker ak shell failed" >&2
  exit 1
fi

live_state "${state}" || { echo "    could not read Authentik back after applying: $(unread)" >&2; exit 1; }
drift="$(declared_py compare "${state}")"
if [[ -n "${drift}" ]]; then
  echo "    applied, and Authentik still differs:" >&2
  cut -f2- <<<"${drift}" | sed 's/^/      /' >&2
  exit 1
fi
echo "    Authentik matches the blueprints"
