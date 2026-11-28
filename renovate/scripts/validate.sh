#!/usr/bin/env bash
# Pre-flight checks. Run before every change, not just the first. setup.sh
# runs it before it touches the host.
#
# Every check here enforces something AGENTS.md records, and each one can
# fail: a check that could not run says so and never counts as a pass. Do not
# disable a check to make a change pass. Change the check, and say why in
# AGENTS.md.
#
# The apps VM's checks of .env and of the firewall, where this VM keeps the
# same guarantee, and what it adds: that Renovate's container holds no more
# than a run needs, that its run falls where renovate.json5's schedule
# expects it, that the workflow it replaces runs only by hand, and that the
# token is in .env alone.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}" || exit 1
fail=0

pass() { printf 'OK    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }
note() { printf 'note  %s\n' "$1"; }

# What a Python check printed, each line to its kind. A line of no kind, or
# nothing at all, is a check that did not finish, and fails.
report() {
  local what="$1" output="$2" line
  [[ -n "${output}" ]] || { bad "${what} printed nothing, so it was NOT checked"; return; }
  while IFS= read -r line; do
    case "${line}" in
      "OK "*) pass "${line#OK }" ;;
      "FAIL "*) bad "${line#FAIL }" ;;
      "NOTE "*) note "${line#NOTE }" ;;
      ?*) bad "${what}: ${line}" ;;
    esac
  done <<<"${output}"
}
nl=$'\n'

# shellcheck source=scripts/lib.sh
source "${ROOT}/scripts/lib.sh"
[[ -f .env ]] || { bad ".env is missing: cp .env.example .env, then fill it in"; exit 1; }
load_env "${ROOT}/.env"
command -v python3 >/dev/null || { bad "python3 is required for the checks below"; exit 1; }

# --- .env as the stacks and the scripts both read it --------------------------
# The stacks read .env as Compose did (tools/quadlet.py), more than KEY=value,
# and load_env reads nothing else. A quoted value, whitespace around it or
# around '=', a ' #' comment, a carriage return or an 'export' is one value in
# every container and another, or none, in every script: the gateway's
# validate.sh makes the same check for the same reason. '$' is refused
# outright: the stacks interpolate it and load_env does not.
envsyntax="$(python3 -I - .env <<'ENVPY'
import re, sys
out = []
for n, raw in enumerate(open(sys.argv[1], newline=""), 1):
    line = raw.rstrip("\n")
    if line.endswith("\r"):
        out.append("line %d ends in a carriage return (CRLF): the stacks drop it, the scripts keep it" % n)
        line = line[:-1]
    if re.match(r"\s*(#|$)", line):
        continue
    m = re.match(r"(\s*)(export\s+)?([A-Za-z_][A-Za-z0-9_]*)(\s*)=(.*)$", line)
    if not m:
        out.append("line %d is not KEY=value, so the scripts skip it" % n)
        continue
    lead, export, key, gap, value = m.groups()
    skipped = [why for wrong, why in ((lead, "is indented"), (export, "starts with 'export'"),
                                      (gap, "has a space before '='")) if wrong]
    if skipped:
        out.append("%s (line %d) %s: the stacks read it, the scripts skip the line" % (key, n, " and ".join(skipped)))
    elif value[:1] in ('"', "'"):
        out.append("%s (line %d) is quoted: the stacks strip the quotes, the scripts keep them" % (key, n))
    elif value != value.strip():
        out.append("%s (line %d) has whitespace around its value: the stacks trim it, the scripts keep it" % (key, n))
    elif " #" in value:
        out.append("%s (line %d) has ' #' in it: the stacks read the rest as a comment, the scripts as the value" % (key, n))
    elif "$" in value:
        out.append("%s (line %d) contains '$': the stacks interpolate it, the scripts do not" % (key, n))
print("\n".join(out) if out else "CLEAN")
ENVPY
)" || envsyntax=STOPPED
if [[ "${envsyntax}" == CLEAN ]]; then
  pass ".env is plain KEY=value throughout, so the stacks and the scripts read the same values"
elif [[ "${envsyntax}" == STOPPED ]]; then
  bad "the check of .env's lines stopped on the error above, so they were NOT checked"
else
  bad ".env has lines the stacks and the scripts read differently: write each as KEY=value, unquoted:"
  printf '%s\n' "${envsyntax}" | sed 's/^/      /'
fi

# It holds the token, which pushes to the branch every host deploys.
mode="$(stat -c %a .env 2>/dev/null)"
if [[ "${mode}" == 600 || "${mode}" == 400 ]]; then
  pass ".env is the operator's alone (${mode})"
else
  bad ".env is mode ${mode:-unknown}, and holds RENOVATE_TOKEN: chmod 600 .env"
fi

# --- the values themselves ------------------------------------------------------
fw_values="$(firewall_values)" ||
  fw_values="firewall_values in scripts/lib.sh did not run: LAN_IF, PI_LAN_IP, ADMIN_SUBNET and DNS_SERVERS were NOT checked"
values="$(FIREWALL_VALUES="${fw_values}" RENOVATE_TOKEN_FORM="${RENOVATE_TOKEN_FORM}" \
          python3 -I - .env .env.example <<'VALUES'
import ipaddress, os, re, sys

env = {}
for raw in open(sys.argv[1]):
    m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)=(.*)$", raw.rstrip("\n"))
    if m:
        env[m.group(1)] = m.group(2)
out = ["FAIL " + line for line in os.environ["FIREWALL_VALUES"].splitlines()]
def fail(msg): out.append("FAIL " + msg)
def note(msg): out.append("NOTE " + msg)

required = "TZ LAN_IF VM_RENOVATE_HOST PI_LAN_IP ADMIN_SUBNET DNS_SERVERS RENOVATE_REPOSITORY RENOVATE_TOKEN".split()
for k in required:
    if not env.get(k):
        fail(f"{k} is empty or missing")

try:
    vm = ipaddress.IPv4Address(env.get("VM_RENOVATE_HOST", ""))
except ValueError:
    fail(f"VM_RENOVATE_HOST={env.get('VM_RENOVATE_HOST', '')!r} is not an IPv4 address")
else:
    if not vm.is_private or vm.is_unspecified or vm.is_loopback or vm.is_link_local or vm.is_reserved:
        fail(f"VM_RENOVATE_HOST {vm} is not a LAN host's private address")
    if str(vm) == env.get("PI_LAN_IP"):
        fail("VM_RENOVATE_HOST is the Pi's address")
    if str(vm) in [s.strip() for s in env.get("DNS_SERVERS", "").split(",")]:
        fail("VM_RENOVATE_HOST is one of DNS_SERVERS")
    try:
        if vm in ipaddress.IPv4Network(env.get("ADMIN_SUBNET", ""), strict=True):
            fail("VM_RENOVATE_HOST lies inside ADMIN_SUBNET, which every host lets in for SSH")
    except ValueError:
        pass

repo = env.get("RENOVATE_REPOSITORY", "")
if repo and not re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}", repo):
    fail(f"RENOVATE_REPOSITORY={repo!r} is not owner/name as GitHub names a repository")

token = env.get("RENOVATE_TOKEN", "")
if token and not re.fullmatch(os.environ["RENOVATE_TOKEN_FORM"], token):
    fail("RENOVATE_TOKEN is not a GitHub token as GitHub writes one: github_pat_..., or ghp_... for a classic one")
elif token.startswith("ghp_"):
    note("RENOVATE_TOKEN is a classic token, which reaches every repository its account can. A fine-grained "
         "one on this repository alone is what docs/02-install.md asks for")

level = env.get("RENOVATE_LOG_LEVEL", "")
if level and level not in ("trace", "debug", "info", "warn", "error", "fatal"):
    fail(f"RENOVATE_LOG_LEVEL={level!r} is none of trace, debug, info, warn, error and fatal")

alert = env.get("ALERT_URL", "")
if alert and not re.fullmatch(r"https?://[^\s\"\\]+", alert):
    fail("ALERT_URL is not an http or https URL free of quotes, backslashes and whitespace, which alert.sh needs")
elif alert.startswith("http://"):
    note("ALERT_URL is plain http: its topic, which is the credential, crosses the internet readable on the way")
elif not alert:
    note("ALERT_URL is empty, so a failed run tells nobody until make smoke is read")

# The gateway's key, as an authorized_keys line takes one after its options:
# an Ed25519 key, the only kind the gateway's make renovate-key makes, and a
# comment of one word. Anything more would be read by sshd as more options or
# keys, under the forced command or around it.
status_key = env.get("GATEWAY_STATUS_KEY", "")
if status_key and not re.fullmatch(r"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5[A-Za-z0-9+/]{48}( [A-Za-z0-9._@-]{1,64})?",
                                   status_key):
    fail("GATEWAY_STATUS_KEY is not one Ed25519 public key as the gateway's make renovate-key SHOW=1 prints it "
         "(ssh-ed25519 AAAA... gateway-renovate-status)")
elif not status_key:
    note("GATEWAY_STATUS_KEY is empty, so the gateway's dashboard shows nothing of this VM's runs")

for k in ("HEALTH_DISK_PCT", "HEALTH_MEM_PCT", "HEALTH_PIDS_PCT"):
    v = env.get(k, "")
    if v and not re.fullmatch(r"[0-9]{1,3}( /[^ =]+=[0-9]{1,3})*", v):
        fail(f"{k}={v!r} is not a whole per cent")

# A key .env.example lacks is read by nothing: a typo, or a setting retired.
try:
    shipped = {m.group(1) for m in (re.match(r"([A-Za-z_][A-Za-z0-9_]*)=", raw) for raw in open(sys.argv[2])) if m}
except OSError as e:
    note(f".env.example could not be read ({e.strerror}), so .env's keys were NOT compared with it")
else:
    for k in sorted(set(env) - shipped):
        note(f"{k} is in .env and not in .env.example, so nothing reads it: a typo, or a setting since retired")

ok = [] if any(o.startswith("FAIL ") for o in out) else ["OK addresses, the repository, the token's form and the alert are consistent"]
print("\n".join(ok + out))
VALUES
)" || values+="${nl}FAIL the values check stopped on the error above, so nothing after it was checked"
report "the values check" "${values}"

# --- rendering --------------------------------------------------------------
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
if render_out="$(render_trees "${ROOT}" "${work}/real" nftables 2>&1)"; then
  pass "the firewall renders with this .env"
else
  bad "the firewall does not render with this .env:"
  printf '%s\n' "${render_out}" | grep ERROR | sed 's/^/      /'
fi
# A template may only use what render.sh substitutes.
known="$(sed -n "/^VARS='/,/'/p" scripts/render.sh | tr -d "'" | sed 's/^VARS=//' | tr ' ' '\n' | sed '/^$/d' | sort -u)"
used="$(grep -rhoE '\$\{[A-Za-z_][A-Za-z0-9_]*\}' config/templates | tr -d '${}' | sort -u)"
unknown="$(comm -13 <(printf '%s\n' "${known}") <(printf '%s\n' "${used}"))"
if [[ -z "${unknown}" ]]; then
  pass "every variable the templates use is one render.sh substitutes"
else
  bad "the templates use variables render.sh does not substitute: ${unknown//$'\n'/ }"
fi

# --- the firewall -----------------------------------------------------------
# nft -c needs a netlink socket even to parse: an unprivileged user namespace
# on Debian 13, else root, or passwordless sudo, each in an empty network
# namespace, as the apps VM's validate.sh checks its own.
nft_file="${work}/real/nftables/renovate.nft"
if [[ ! -f "${nft_file}" ]]; then
  bad "the firewall did not render: its syntax was NOT checked"
elif ! command -v nft >/dev/null; then
  note "nft is not installed here: the firewall's syntax was NOT checked"
else
  if [[ $EUID -eq 0 ]]; then
    nft_out="$(unshare --net nft -c -f "${nft_file}" 2>&1)"; nft_rc=$?
  elif unshare -rn true 2>/dev/null; then
    nft_out="$(unshare -rn nft -c -f "${nft_file}" 2>&1)"; nft_rc=$?
  elif sudo -n true 2>/dev/null; then
    nft_out="$(sudo -n unshare --net nft -c -f "${nft_file}" 2>&1)"; nft_rc=$?
  else
    nft_rc=200
  fi
  case "${nft_rc}" in
    0) pass "the firewall parses (nft -c)" ;;
    200) note "the firewall's syntax was NOT checked: nft -c needs root, a user namespace or sudo" ;;
    *) bad "the firewall does not parse:"; printf '%s\n' "${nft_out}" | sed 's/^/      /' ;;
  esac
fi

# What the rendered table must say, in the order it must say it. The apps
# VM walks its table over every flow. This one has three chains of a few
# rules, held to their text and order: the one service in is SSH from the
# Pi and the admin range, nothing is forwarded, and the account Renovate
# runs as, by its UID, reaches the resolvers' 53, then nothing at home,
# then HTTPS, then nothing, while every other account passes.
if [[ -f "${nft_file}" ]]; then
  rules="$(STACK_UID="${STACK_UID}" python3 -I - "${nft_file}" <<'RULES'
import os, re, sys
text = open(sys.argv[1]).read()
out = []
def chain(name):
    m = re.search(r"chain %s \{(.*?)\n  \}" % name, text, re.S)
    if not m:
        return None
    rules, held = [], ""
    for l in m.group(1).splitlines():
        l = l.strip()
        if not l or l.startswith("#"):
            continue
        # A rule nft reads across lines, a set's elements broken after a comma.
        held = (held + " " + l).strip() if held else l
        if not held.endswith(","):
            rules.append(held)
            held = ""
    return rules
inp, fwd, outp = chain("input"), chain("forward"), chain("output")
if inp is None or fwd is None or outp is None:
    print("FAIL the rendered table lacks its input, forward or output chain")
    sys.exit()
if not inp[0].startswith("type filter hook input priority filter; policy drop;"):
    out.append("FAIL the input chain's policy is not drop")
accepts = [l for l in inp[1:] if re.search(r"\baccept\b", l)]
allowed = (r"ct state established,related accept", r"iif lo accept", r"ip protocol icmp icmp type \{",
           r"icmpv6 type \{", r"udp sport 67 udp dport 68 accept",
           r'iifname "[^"]+" ip saddr @ssh_from tcp dport 22 accept')
for l in accepts:
    if not any(re.match(a, l) for a in allowed):
        out.append("FAIL the input chain accepts more than SSH from the Pi and the admin range: " + l)
if not any(re.match(allowed[-1], l) for l in inp):
    out.append("FAIL the input chain has no SSH accept for the Pi and the admin range, so setup would lock itself out")
if not fwd[0].startswith("type filter hook forward priority filter; policy drop;"):
    out.append("FAIL the forward chain's policy is not drop, and nothing on this VM routes")
for l in fwd[1:]:
    if re.search(r"\baccept\b", l):
        out.append("FAIL the forward chain accepts something: " + l)
uid = os.environ["STACK_UID"]
want = [r"type filter hook output priority filter; policy accept;",
        r"ct state established,related accept",
        r"meta skuid != %s accept$" % re.escape(uid),
        r'oifname "[^"]+" ip daddr @resolvers meta l4proto \{ tcp, udp \} th dport 53 accept',
        r"meta nfproto ipv6 counter drop",
        r"ip daddr @private counter drop",
        r"tcp dport 443 accept",
        r"counter drop"]
got = [re.sub(r' comment "[^"]*"$', "", l) for l in outp]
if len(got) != len(want) or not all(re.match(w, g) for w, g in zip(want, got)):
    out.append("FAIL the output chain is not, in order: %s" % " | ".join(want))
print("\n".join(out) if out else "OK the firewall admits SSH from the Pi and the admin range alone, forwards nothing, "
      "and gives UID %s the resolvers' 53 and HTTPS to the internet, after refusing home" % uid)
RULES
)" || rules="FAIL the check of the table's rules stopped on the error above"
  report "the check of the table's rules" "${rules}"
fi

# --- Proxmox's firewall around the VM ---------------------------------------
pve="$(proxmox_firewall 2>&1)" || pve="CANNOT: ${pve}"
if [[ "${pve}" == CANNOT:* ]]; then
  bad "Proxmox's firewall for this VM does not render: ${pve#CANNOT: }"
else
  pvecheck="$(PVE="${pve}" python3 -I - <<'PVE'
import ipaddress, os, re
text = os.environ["PVE"].splitlines()
out = []
opts = dict(l.split(": ", 1) for l in text if re.match(r"^[a-z_]+: ", l))
for k, v in (("enable", "1"), ("policy_in", "DROP"), ("policy_out", "DROP"), ("dhcp", "0"), ("ipfilter", "1")):
    if opts.get(k) != v:
        out.append(f"FAIL Proxmox's file sets {k} to {opts.get(k)!r}, not {v}")
rules = [l for l in text if re.match(r"^(IN|OUT) ", l)]
if not rules or rules[-2:] != ["IN DROP # everything else, whatever policy_in says",
                               "OUT DROP -log info # everything else, whatever policy_out says"]:
    out.append("FAIL Proxmox's file does not end in a drop each way")
home = [ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10")]
for l in rules:
    m = re.match(r"^IN ACCEPT -source (\S+)", l)
    if m and "-dport 22" not in l and "-p icmp" not in l:
        out.append("FAIL Proxmox's file lets something in other than SSH and ping: " + l)
    m = re.match(r"^OUT ACCEPT -dest (\S+)(.*)$", l)
    if m and "the internet" in l:
        for n in m.group(1).split(","):
            net = ipaddress.ip_network(n)
            if any(net.overlaps(h) for h in home):
                out.append(f"FAIL Proxmox's file grants {net}, which is home, as the internet")
print("\n".join(out) if out else "OK Proxmox's file for this VM drops by default each way, lets in SSH and ping "
      "alone, and grants the internet as public ranges only")
PVE
)" || pvecheck="FAIL the check of Proxmox's file stopped on the error above"
  report "the check of Proxmox's file" "${pvecheck}"
fi

# --- compose.yaml -------------------------------------------------------------
# The service as the run resolves it (../tools/quadlet.py, which reads
# compose.yaml as Compose did), and the line that keeps the token out of
# the file. Renovate needs no capability, no port, no socket and no file of
# the host's: its cache is a volume of its own, and its clone, which carries
# the token, a tmpfs over the volume's repos/, never on the disk.
if ! grep -qxE '      RENOVATE_TOKEN:' compose.yaml; then
  bad "compose.yaml does not take RENOVATE_TOKEN from run.sh's environment as a bare key, so the token would be written somewhere"
fi
if config="$(python3 -I "${STACK_TOOLS}/quadlet.py" config "${ROOT}" --profile job --format json 2>&1)"; then
  composecheck="$(python3 -I -c '
import json, re, sys
c = json.load(sys.stdin)
out = []
svcs = c.get("services", {})
if set(svcs) != {"renovate"}:
    out.append("FAIL compose.yaml declares %s, not Renovate alone" % ", ".join(sorted(svcs)))
s = svcs.get("renovate", {})
image = s.get("image", "")
if not re.fullmatch(r"[a-z0-9./-]+:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}", image):
    out.append("FAIL Renovate'"'"'s image %r is not pinned as name:tag@sha256:<index digest>" % image)
if s.get("profiles") != ["job"]:
    out.append("FAIL Renovate does not carry the job profile alone, so a start of the stacks would start it")
if s.get("network_mode") != "pasta":
    out.append("FAIL Renovate is not on pasta, whose connections are the account'"'"'s own, which the firewall polices")
if "no-new-privileges:true" not in (s.get("security_opt") or []):
    out.append("FAIL Renovate lacks no-new-privileges")
if s.get("cap_drop") != ["ALL"] or s.get("cap_add"):
    out.append("FAIL Renovate does not drop every capability, or adds one")
if s.get("privileged"):
    out.append("FAIL Renovate is privileged")
if not isinstance(s.get("pids_limit"), int) or s.get("pids_limit", 0) <= 0:
    out.append("FAIL Renovate has no PID limit, as every service in the estate has")
if s.get("ports"):
    out.append("FAIL Renovate publishes a port")
clone_in_memory = False
for v in s.get("volumes") or []:
    if v.get("type") == "volume" and v.get("source") == "cache" and v.get("target") == "/tmp/renovate":
        continue
    if v.get("type") == "tmpfs" and v.get("target") == "/tmp/renovate/repos":
        clone_in_memory = True
        if (v.get("tmpfs") or {}).get("mode") != 0o1777:
            out.append("FAIL the clone'"'"'s tmpfs is not mode 1777: it then takes the root-owned mountpoint'"'"'s, and every run after the first is refused its clone")
        continue
    out.append("FAIL Renovate mounts %s at %s: its cache volume and its clone'"'"'s tmpfs are all it may hold" % (v.get("source") or v.get("type"), v.get("target")))
if s.get("tmpfs"):
    out.append("FAIL Renovate has tmpfs mounts outside its volumes, %s" % ", ".join(s["tmpfs"]))
if not clone_in_memory:
    out.append("FAIL Renovate'"'"'s clone, whose remote carries the token, is not on a tmpfs at /tmp/renovate/repos, so a run killed partway leaves the token on the disk")
env = s.get("environment") or {}
want = {"RENOVATE_PLATFORM": "github", "RENOVATE_ONBOARDING": "false", "RENOVATE_REQUIRE_CONFIG": "required",
        "RENOVATE_ALLOWED_COMMANDS": "[\"^python3 tools/estate\\\\.py (sync-local-tags|facts --write)$\"]"}
# The model prints an escaped dollar as written, and the container gets one.
for k, v in want.items():
    if (env.get(k) or "").replace("$$", "$") != v:
        out.append("FAIL Renovate'"'"'s %s is %r, not %r" % (k, env.get(k), v))
if "RENOVATE_TOKEN" not in env:
    out.append("FAIL Renovate is not given RENOVATE_TOKEN")
print("\n".join(out) if out else "OK compose.yaml runs Renovate alone, pinned, as a job, on pasta, with no capability, port, socket or host file, its clone in memory, and with the workflow'"'"'s settings")
' <<<"${config}" 2>&1)" || composecheck="FAIL the check of compose.yaml stopped: ${composecheck}"
  report "the check of compose.yaml" "${composecheck}"
  if args="$(python3 -I "${STACK_TOOLS}/quadlet.py" run-args "${ROOT}" renovate --env-file /dev/null --rootless 2>&1 | tr '\0' ' ')" &&
     [[ "${args}" == *"--network pasta "* ]]; then
    pass "run.sh's podman run renders from compose.yaml, rootless, on pasta"
  else
    bad "run.sh's podman run does not render from compose.yaml: ${args:0:300}"
  fi
else
  bad "compose.yaml cannot be read with this .env:"
  printf '%s\n' "${config}" | grep -v -i token | sed 's/^/      /' | head -5
fi

# --- the schedule -----------------------------------------------------------
# Monday's first six hours in Sydney are when renovate.json5 lets the week's
# digest refresh be proposed. A run outside them never proposes it. The
# timer's time, its weekday and its zone are held to renovate.json5's.
json5=../renovate.json5
if [[ ! -f "${json5}" ]]; then
  note "../renovate.json5 is absent: the run's time was NOT checked against Renovate's schedule"
else
  sched="$(RUN_AT="${RENOVATE_RUN_AT}" python3 -I - "${json5}" <<'SCHED'
import os, re, sys
text = open(sys.argv[1]).read()
out = []
m = re.fullmatch(r"Mon \*-\*-\* (\d{2}):(\d{2}):(\d{2}) (\S+)", os.environ["RUN_AT"])
if not m:
    print("FAIL RENOVATE_RUN_AT in scripts/lib.sh is not Mon *-*-* HH:MM:SS <zone>")
    sys.exit()
hour, zone = int(m.group(1)), m.group(4)
tz = re.search(r'^\s*timezone:\s*"([^"]+)"', text, re.M)
if not tz:
    out.append("FAIL renovate.json5 names no timezone")
elif tz.group(1) != zone:
    out.append(f"FAIL the run is at {zone}'s time, and renovate.json5 reads its schedule in {tz.group(1)}'s")
rule = re.search(r'matchUpdateTypes:\s*\["digest"\][^}]*?schedule:\s*\["([^"]+)"\]', text, re.S)
if not rule:
    out.append("FAIL renovate.json5 has no schedule for its digest group, which the run's time is held to")
else:
    f = rule.group(1).split()
    lo, _, hi = f[1].partition("-")
    if len(f) != 5 or f[4] != "1" or not (int(lo) <= hour <= int(hi or lo)):
        out.append(f"FAIL the run, Monday at {hour:02d}:{m.group(2)}, falls outside the digest group's schedule, {rule.group(1)!r}")
print("\n".join(out) if out else f"OK Renovate runs on Mondays at {hour:02d}:{m.group(2)} in {zone}, inside the hours "
      "renovate.json5 gives the week's digest refresh")
SCHED
)" || sched="FAIL the check of the run's time stopped on the error above"
  report "the check of the run's time" "${sched}"
fi
if command -v systemd-analyze >/dev/null; then
  if next="$(systemd-analyze calendar "${RENOVATE_RUN_AT}" 2>&1)"; then
    pass "systemd reads the run's time. Next: $(sed -n 's/^ *Next elapse: //p' <<<"${next}" | head -n1)"
  else
    bad "systemd cannot read the run's time '${RENOVATE_RUN_AT}':"
    printf '%s\n' "${next}" | sed 's/^/      /' | head -3
  fi
else
  note "systemd-analyze is not on this machine, so the run's time was read by its pattern only"
fi

# --- the workflow it replaces, and renovate.json5 ------------------------------
# GitHub's runner is the fallback, by hand alone: a schedule there would run
# a second Renovate beside this one's, each pushing over the other's work.
workflow=../.github/workflows/renovate.yml
if [[ ! -f "${workflow}" ]]; then
  note "${workflow} is absent: that it runs by hand alone was NOT checked"
else
  wf="$(python3 -I - "${workflow}" "${json5}" <<'WF'
import os, re, sys
text = open(sys.argv[1]).read()
out = []
on = re.search(r"^on:\s*\n((?:[ \t]+.*\n|\s*\n)+)", text, re.M)
if not on:
    out.append("FAIL the workflow has no on: block")
else:
    if re.search(r"^\s+schedule:", on.group(1), re.M):
        out.append("FAIL the workflow still runs on a schedule, beside this VM's run")
    if not re.search(r"^\s+workflow_dispatch:", on.group(1), re.M):
        out.append("FAIL the workflow cannot be started by hand, so there is no fallback")
if "renovate/scripts/run.sh" not in text:
    out.append("FAIL the workflow does not run renovate/scripts/run.sh, so its run is not this VM's")
if "ghcr.io/renovatebot/renovate:" in text:
    out.append("FAIL the workflow names Renovate's image itself: compose.yaml is its one pin")
if "secrets.RENOVATE_TOKEN" not in text:
    out.append("FAIL the workflow does not take RENOVATE_TOKEN from the repository's secrets")
if os.path.isfile(sys.argv[2]):
    j = open(sys.argv[2]).read()
    if "renovate\\\\.yml" in j:
        out.append("FAIL renovate.json5 still has a manager for Renovate's image in renovate.yml")
    if "compose\\\\.yaml$/" not in j:
        out.append("FAIL renovate.json5's docker-compose manager does not read compose.yaml, so Renovate would not move its own pin")
    for cmd in re.findall(r'"(python3 tools/estate\.py [^"]+)"', j):
        if not re.fullmatch(r"python3 tools/estate\.py (sync-local-tags|facts --write)", cmd):
            out.append(f"FAIL renovate.json5 runs {cmd!r} after a move, which RENOVATE_ALLOWED_COMMANDS refuses")
print("\n".join(out) if out else "OK the workflow runs by hand alone, through run.sh and compose.yaml, and "
      "renovate.json5 moves compose.yaml's pin and runs only the commands the run allows")
WF
)" || wf="FAIL the check of the workflow stopped on the error above"
  report "the check of the workflow" "${wf}"
fi

# --- no secret in anything git holds ------------------------------------------
if [[ -n "${RENOVATE_TOKEN:-}" && ${#RENOVATE_TOKEN} -ge 16 ]]; then
  held="$(grep -rlF -- "${RENOVATE_TOKEN}" compose.yaml config docs scripts README.md AGENTS.md .env.example 2>/dev/null)"
  if [[ -n "${held}" ]]; then
    bad "RENOVATE_TOKEN's value is in ${held//$'\n'/, } - it belongs in .env alone, which git never sees"
  else
    pass "RENOVATE_TOKEN's value is in .env alone"
  fi
fi

# --- the scripts ------------------------------------------------------------
for f in scripts/*.sh; do
  if [[ "$(head -c 2 "${f}")" == '#!' ]] || [[ "${f}" == scripts/lib.sh ]]; then
    bash -n "${f}" || bad "${f} does not parse"
  fi
done
if command -v shellcheck >/dev/null; then
  if sc="$(shellcheck -x -S warning scripts/*.sh 2>&1)"; then
    pass "shellcheck finds nothing at warning level"
  else
    bad "shellcheck:"; printf '%s\n' "${sc}" | sed 's/^/      /'
  fi
else
  note "shellcheck is not installed: the scripts were only parsed"
fi
# Every timer schedule.sh writes names TZ's zone, and systemd refuses one
# whose zone it cannot read, so systemd's own parser judges TZ.
if [[ -n "${TZ:-}" ]]; then
  if ! command -v systemd-analyze >/dev/null; then
    note "TZ NOT checked as a zone: systemd-analyze is not installed here"
  elif systemd-analyze calendar "daily ${TZ}" >/dev/null 2>&1; then
    pass "TZ=${TZ} is a zone systemd reads, which every timer here names"
  else
    bad "TZ=${TZ} is not a zone systemd reads, and every timer schedule.sh writes names it: pick one from timedatectl list-timezones"
  fi
fi
# A script nobody runs is worse than none: each is a setup.sh step, a unit
# schedule.sh installs, or a tool listed here as run by hand.
outside=(lib.sh render.sh validate.sh proxmox-firewall.sh)
for f in scripts/*.sh; do
  base="$(basename "${f}")"
  [[ " ${outside[*]} " == *" ${base} "* ]] && continue
  grep -qF "${base}" scripts/setup.sh scripts/schedule.sh ||
    bad "${base} is neither a setup.sh step, a scheduled unit nor listed as run by hand"
done

exit "${fail}"
