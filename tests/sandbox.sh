#!/usr/bin/env bash
# The sandbox: each host of the estate as a box, a Debian 13 container of
# root's Podman with systemd as PID 1 and Podman's own stack inside, made from
# tests/sandbox/, to install into, break and put back as often as a change
# needs. docs/sandbox.md is its page.
#
#   tests/sandbox.sh build                  the box image, from tests/sandbox/
#   tests/sandbox.sh up HOST [OPTION...]    make HOST's box and start it, or
#                                           start it again
#     --isolated                            no network: eth0 alone, with the
#                                           host's address
#     --images                              read images from this machine's
#                                           store too (gateway, standby, media)
#     --env FILE                            set FILE's values over the box's
#                                           .env, again and again if given so
#   tests/sandbox.sh sync HOST              the working tree into the box again
#   tests/sandbox.sh run HOST [--root] CMD  CMD in the box's checkout of HOST
#   tests/sandbox.sh shell HOST [--root]    a shell there
#   tests/sandbox.sh pull HOST              the images HOST's box runs, pulled
#                                           into this machine's store
#   tests/sandbox.sh snapshot HOST NAME     keep the box as it stands
#   tests/sandbox.sh restore HOST NAME      put it back as it stood then
#   tests/sandbox.sh forget HOST NAME       drop that snapshot
#   tests/sandbox.sh ls                     the image, the boxes and snapshots
#   tests/sandbox.sh down HOST              stop the box, keeping everything
#   tests/sandbox.sh rm HOST                remove the box, its snapshots kept
#   tests/sandbox.sh check [RUN...]         tests/validate.sh --strict in a new
#                                           box, every tool CI has at hand
#
# HOST is gateway, standby, media, apps, personal or renovate. A new box holds
# the working tree at /opt/selfhost, owned by its account estate, who has
# sudo without a password, and HOST's .env from tests/fixtures. It sits on
# estate-sb-lan, a Podman network on the fixtures' LAN with the router's
# address as its gateway, at the address the fixtures give HOST, so boxes
# reach each other as the hosts do, and the internet through this machine.
# A box never sees the working tree itself: sync copies it in, so a run
# tests what was synced, and it never sees a real .env unless --env gives one.
#
# Run it as root: a box is a privileged container, as Podman in a box needs.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SANDBOX="${ROOT}/tests/sandbox"
IMAGE=localhost/estate-sandbox:trixie
SNAPSHOTS=localhost/estate-sandbox-snapshot
LAN=estate-sb-lan
OPERATOR=estate
CHECKOUT=/opt/selfhost

usage() { sed -n '2,/^[^#]/p' "$0" | sed '$d' | sed 's/^# \?//'; }
die() { echo "$*" >&2; exit 1; }

# A value from a fixture, as its .env gives it.
fixture() { sed -n "s/^$2=//p" "${ROOT}/tests/fixtures/$1.env" | tail -n 1; }

# Each host's address on the fixtures' LAN, where the gateway's fixture
# expects to find it.
address() {
  case "$1" in
    gateway) fixture gateway PI_LAN_IP ;;
    standby) fixture standby STANDBY_LAN_IP ;;
    media) fixture gateway VM_MEDIA_HOST ;;
    apps) fixture gateway VM_APPS_HOST ;;
    personal) fixture gateway VM_PERSONAL_HOST ;;
    renovate) fixture gateway VM_RENOVATE_HOST ;;
    *) return 1 ;;
  esac
}

box() { echo "estate-sb-$1"; }

# The box's volumes, as name:path. Podman's storage cannot sit on the box's
# own overlay, so root's, each login's under /home, and a rootless host's
# account's, are volumes.
volumes() {
  echo "estate-sb-$1-containers:/var/lib/containers"
  echo "estate-sb-$1-home:/home"
  case "$1" in apps | personal | renovate) echo "estate-sb-$1-account:/var/lib/selfhost-$1" ;; esac
}

running() { [[ "$(podman container inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == true ]]; }
label() { podman inspect -f "{{index .Config.Labels \"$2\"}}" "$1" 2>/dev/null; }
image_label() { podman image inspect -f "{{index .Labels \"$2\"}}" "$1" 2>/dev/null; }

# What the image is built from: a box image older than these files predates
# a change to them.
source_id() {
  cat "${SANDBOX}/Containerfile" "${SANDBOX}/init.sh" "${SANDBOX}/boot.sh" \
    "${SANDBOX}/estate-sandbox.service" "${ROOT}/tools/host-packages.txt" "${ROOT}/tools/host-packages.sh" \
    "${ROOT}/tools/go/Containerfile" |
    sha256sum | cut -c1-16
}

need_host() {
  address "${1:-}" >/dev/null || die "No such host: ${1:-}. One of gateway, standby, media, apps, personal or renovate."
}

need_box() {
  podman container exists "$(box "$1")" || die "No box for $1: tests/sandbox.sh up $1"
}

need_running() {
  need_box "$1"
  running "$(box "$1")" || die "$(box "$1") is stopped: tests/sandbox.sh up $1"
}

need_name() {
  [[ "${1:-}" =~ ^[a-z0-9][a-z0-9._-]{0,39}$ ]] || die "A snapshot's name is lower case letters, digits, dots, dashes and underscores."
}

lan_network() {
  podman network exists "${LAN}" && return 0
  local subnet router
  subnet="$(fixture gateway LAN_SUBNET)"
  router="$(fixture gateway ROUTER_IP)"
  podman network create --subnet "${subnet}" --gateway "${router}" --label estate.sandbox=lan "${LAN}" >/dev/null ||
    { echo "Could not make ${LAN} on ${subnet}, the fixtures' LAN. Where this machine is on that subnet itself," >&2
      echo "Podman refuses it: use --isolated." >&2; return 1; }
  echo "Made ${LAN}: ${subnet}, the router's ${router} its gateway."
}

graphroot() { podman info --format '{{.Store.GraphRoot}}'; }

# Makes a box's container, not started. Its address, network and whether it
# reads this machine's images are labels, which a snapshot keeps.
make_box() {
  local host="$1" image="$2" network="$3" share="$4" name args=() v
  name="$(box "${host}")"
  args=(--name "${name}" --hostname "${host}" --privileged --systemd=always
    --label "estate.sandbox.host=${host}" --label "estate.sandbox.network=${network}"
    --label "estate.sandbox.images=${share}")
  while IFS= read -r v; do args+=(-v "${v}"); done < <(volumes "${host}")
  if [[ "${network}" == lan ]]; then
    lan_network || return 1
    args+=(--network "${LAN}:ip=$(address "${host}"),interface_name=eth0")
  else
    args+=(--network none)
  fi
  [[ "${share}" == 1 ]] && args+=(-v "$(graphroot):/var/lib/estate-sandbox/images:ro")
  podman create -q "${args[@]}" "${image}" >/dev/null
}

# The box's own settings, read at each boot by tests/sandbox/boot.sh.
box_env() {
  local host="$1" network="$2" share="$3" prefix
  prefix="$(fixture gateway LAN_SUBNET)"
  printf 'BOX_HOST=%s\nBOX_NETWORK=%s\nBOX_ADDRESS=%s/%s\nBOX_ROUTER=%s\nBOX_IMAGES=%s\n' \
    "${host}" "${network}" "$(address "${host}")" "${prefix##*/}" "$(fixture gateway ROUTER_IP)" "${share}"
}

# Until systemd has finished starting the box: systemctl answers nothing
# until PID 1 is systemd, then waits for the boot to end.
booted() {
  local deadline=$((SECONDS + 180)) state=""
  while ((SECONDS < deadline)); do
    state="$(timeout $((deadline - SECONDS)) podman exec "$1" systemctl is-system-running --wait 2>/dev/null)"
    case "${state}" in running | degraded | maintenance | stopping) break ;; esac
    sleep 1
  done
  echo "${state}"
}

# A unit named for a container's ID is one run of its health check, which
# fails while the container is still starting, as on a host. Those are
# counted, and only other units are named.
start_box() {
  local name state failed checks pattern='^[0-9a-f]{64}-[0-9a-f]+\.service$'
  name="$(box "$1")"
  running "${name}" || podman start "${name}" >/dev/null || return 1
  state="$(booted "${name}")"
  case "${state}" in
    running) ;;
    degraded)
      failed="$(podman exec "${name}" systemctl list-units --state=failed --plain --no-legend 2>/dev/null | awk '{print $1}')"
      checks="$(grep -cE "${pattern}" <<<"${failed}")"
      failed="$(grep -vE "${pattern}" <<<"${failed}" | paste -sd ' ')"
      [[ -n "${failed}" ]] && echo "note  ${name}'s systemd is degraded, these failed: ${failed}"
      case "${checks}" in
        0) ;;
        1) echo "note  a health check of ${name}'s containers has failed so far, as one does while a stack starts: podman ps in the box shows each one's health" ;;
        *) echo "note  ${checks} health checks of ${name}'s containers have failed so far, as they do while a stack starts: podman ps in the box shows each one's health" ;;
      esac ;;
    *) echo "${name}'s systemd did not finish starting in 180 seconds: ${state:-no answer}" >&2; return 1 ;;
  esac
  podman exec "${name}" journalctl -b -u estate-sandbox.service -o cat --no-pager 2>/dev/null |
    grep -v -E '^(Starting|Finished) ' | sed 's/^/note  /'
  return 0
}

# Each KEY= line of a file set over an .env's, as tests/validate.sh sets
# gateway-failover.env over the gateway's fixture.
overlay_env() {
  local target="$1" line key
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ "${line}" =~ ^([A-Za-z_][A-Za-z0-9_]*)= ]] || continue
    key="${BASH_REMATCH[1]}"
    sed -i "/^${key}=/d" "${target}"
    printf '%s\n' "${line}" >>"${target}"
  done <"$2"
}

# The box's .env: the fixture's, or the box's own when it has one, with each
# file given set over it. It goes in through stdin, never an argument.
write_env() {
  local host="$1" fresh="$2" name work f
  shift 2
  name="$(box "${host}")"
  work="$(mktemp)"
  if [[ "${fresh}" == 1 ]]; then
    cat "${ROOT}/tests/fixtures/${host}.env" >"${work}"
  else
    podman exec "${name}" cat "${CHECKOUT}/${host}/.env" >"${work}" 2>/dev/null ||
      cat "${ROOT}/tests/fixtures/${host}.env" >"${work}"
  fi
  for f in "$@"; do overlay_env "${work}" "${f}"; done
  podman exec -i -u "${OPERATOR}" "${name}" sh -c "umask 077 && cat > ${CHECKOUT}/${host}/.env" <"${work}"
  local rc=$?
  rm -f -- "${work}"
  return "${rc}"
}

cmd_build() {
  local packages backports gopkgs gobin iid rc=0
  packages="$(awk '$1 == "debian" { print $2 }' "${ROOT}/tools/host-packages.txt" | sort -u | paste -sd ' ')"
  backports="$(awk '$1 == "backports" { print $2 }' "${ROOT}/tools/host-packages.txt" | sort -u | paste -sd ' ')"
  gopkgs="$(awk '$1 == "go" { for (i = 5; i <= NF; i++) if ($i ~ /^mod=/) print substr($i, 5) "/cmd/" $2 "@" substr($3, 2) }' \
    "${ROOT}/tools/host-packages.txt" | sort -u | paste -sd ' ')"
  gobin="$(mktemp -d)" iid="$(mktemp)"
  if [[ -n "${gopkgs}" ]]; then
    podman build --network host --layers=false --iidfile "${iid}" --build-arg "GO_PACKAGES=${gopkgs}" \
      -f "${ROOT}/tools/go/Containerfile" -o "type=local,dest=${gobin}" "${ROOT}/tools/go" || rc=$?
    [[ -s "${iid}" ]] && podman rmi -f "$(cat "${iid}")" >/dev/null 2>&1
  fi
  (( rc == 0 )) && podman build --build-arg "PACKAGES=${packages}" --build-arg "BACKPORTS=${backports}" \
    --build-context "tools=${ROOT}/tools" --build-context "gobin=${gobin}" \
    --label "estate.sandbox.source=$(source_id)" -t "${IMAGE}" "${SANDBOX}" || rc=1
  rm -rf -- "${gobin:?}" "${iid:?}"
  (( rc == 0 )) || die "The box image did not build."
  echo "Built ${IMAGE}, with every Debian package tools/host-packages.txt names, backports' among them, and its Go commands built at their pins."
}

cmd_up() {
  local host="${1:-}" network=lan share=0 envs=() name fresh=0 was
  need_host "${host}"
  shift
  while (($#)); do
    case "$1" in
      --isolated) network=isolated ;;
      --images) share=1 ;;
      --env) [[ -f "${2:-}" ]] || die "--env needs a file."; envs+=("$2"); shift ;;
      *) die "Unknown option for up: $1" ;;
    esac
    shift
  done
  name="$(box "${host}")"
  if podman container exists "${name}"; then
    was="$(label "${name}" estate.sandbox.network) $(label "${name}" estate.sandbox.images)"
    [[ "${was}" == "${network} ${share}" ]] ||
      echo "note  ${name} was made with network ${was% *} and images ${was#* }, and keeps them: rm it and up again to change them."
    [[ "$(podman inspect -f '{{.Image}}' "${name}")" == "$(podman image inspect -f '{{.Id}}' "${IMAGE}" 2>/dev/null)" ]] ||
      echo "note  ${name} runs an earlier box image, or a snapshot's: rm it and up again to move it to the current one."
  else
    podman image exists "${IMAGE}" || die "No box image yet: tests/sandbox.sh build"
    [[ "$(image_label "${IMAGE}" estate.sandbox.source)" == "$(source_id)" ]] ||
      echo "note  ${IMAGE} was built from other files than tests/sandbox/ and tools/host-packages.txt hold now: tests/sandbox.sh build"
    if [[ "${share}" == 1 ]] && [[ "${host}" == apps || "${host}" == personal || "${host}" == renovate ]]; then
      die "--images is for root's Podman: ${host}'s stacks run rootless, as an account that could not use root's images, so its box pulls its own."
    fi
    make_box "${host}" "${IMAGE}" "${network}" "${share}" || die "Could not make ${name}."
    local cfg
    cfg="$(mktemp)"
    box_env "${host}" "${network}" "${share}" >"${cfg}"
    podman cp "${cfg}" "${name}:/etc/estate-sandbox/box.env" || { rm -f -- "${cfg}"; die "Could not write ${name}'s box.env."; }
    rm -f -- "${cfg}"
    fresh=1
  fi
  start_box "${host}" || die "${name} did not start: podman logs ${name}"
  if ! podman exec "${name}" test -d "${CHECKOUT}"; then
    in_box "${name}" root / bash -c "
      { id -u ${OPERATOR} >/dev/null 2>&1 || useradd --create-home --uid 1000 --user-group --groups sudo --shell /bin/bash ${OPERATOR}; } &&
      printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' ${OPERATOR} > /etc/sudoers.d/estate-sandbox &&
      chmod 440 /etc/sudoers.d/estate-sandbox &&
      loginctl enable-linger ${OPERATOR} &&
      install -d -o ${OPERATOR} -g ${OPERATOR} -m 755 ${CHECKOUT}" </dev/null ||
      die "Could not make ${name}'s account and checkout."
  fi
  if ! podman exec "${name}" test -e /var/lib/estate-sandbox/synced; then
    cmd_sync "${host}" || exit 1
  fi
  podman exec "${name}" test -e "${CHECKOUT}/${host}/.env" || fresh=1
  if [[ "${fresh}" == 1 || ${#envs[@]} -gt 0 ]]; then
    write_env "${host}" "${fresh}" "${envs[@]}" || die "Could not write ${name}'s .env."
    echo "${CHECKOUT}/${host}/.env: $( ((fresh)) && echo "tests/fixtures/${host}.env" || echo "the box's own")$( ((${#envs[@]})) && printf ', with %s over it' "${envs[*]}")."
  fi
  echo "${name} is up: $(address "${host}") on $([[ "$(label "${name}" estate.sandbox.network)" == lan ]] && echo "${LAN}" || echo "no network"), images $([[ "$(label "${name}" estate.sandbox.images)" == 1 ]] && echo "its own and this machine's" || echo "its own")."
  echo "Next: tests/sandbox.sh run ${host} ./scripts/setup.sh"
}

# The working tree into the box: what git tracks and each new file it does
# not ignore, as tests/validate.sh copies it, owned by the box's account. A
# file synced before and gone from the tree now is removed. Nothing else in
# the checkout is touched: the .env, and what the host's runs wrote, stay.
cmd_sync() {
  local host="${1:-}" name list old gone rc=0
  need_host "${host}"
  need_running "${host}"
  name="$(box "${host}")"
  list="$(mktemp)" old="$(mktemp)" gone="$(mktemp)"
  (cd "${ROOT}" && git ls-files -z --cached --others --exclude-standard) |
    while IFS= read -r -d '' f; do
      [[ -e "${ROOT}/${f}" || -L "${ROOT}/${f}" ]] && printf '%s\0' "${f}"
    done | sort -z >"${list}"
  podman exec "${name}" cat /var/lib/estate-sandbox/synced >"${old}" 2>/dev/null || : >"${old}"
  comm -z -23 "${old}" "${list}" >"${gone}"
  (cd "${ROOT}" && tar --null -T "${list}" -cf -) |
    podman exec -i -u "${OPERATOR}" "${name}" tar -C "${CHECKOUT}" -xf - || rc=1
  if [[ ${rc} -eq 0 && -s "${gone}" ]]; then
    podman exec -i -u "${OPERATOR}" -w "${CHECKOUT}" "${name}" xargs -0 -r rm -f -- <"${gone}" || rc=1
  fi
  [[ ${rc} -eq 0 ]] && { podman exec -i "${name}" sh -c 'cat > /var/lib/estate-sandbox/synced' <"${list}" || rc=1; }
  [[ ${rc} -eq 0 ]] &&
    echo "Synced $(tr -cd '\0' <"${list}" | wc -c) files into ${name}:${CHECKOUT}, $(tr -cd '\0' <"${gone}" | wc -c) gone from the tree removed."
  rm -f -- "${list}" "${old}" "${gone}"
  [[ ${rc} -eq 0 ]] || echo "The sync into ${name} failed." >&2
  return "${rc}"
}

# CMD as USER in DIR, as a unit of the box's own systemd, not as a process
# beside it: on a machine that mounts cgroup v1, what podman exec starts
# sits outside the box's cgroups, and logind refuses it, so loginctl and
# systemctl --user fail, where a unit runs as a login's would. The account's
# session is the one its linger keeps, as a login over SSH would have one.
# systemd-run looks for CMD from where it runs, so it runs in DIR too. What
# CMD leaves running outlives it, as a login's does on a host, Debian's
# logind keeping a user's processes: conmon among them, which podman run -d
# leaves in the unit's own cgroup when it runs in one, and which the unit's
# end would otherwise kill, leaving its container without a log or a stop.
in_box() {
  local name="$1" user="$2" dir="$3" opts
  shift 3
  opts=(--quiet --wait --collect -p KillMode=process "--uid=${user}" "--working-directory=${dir}"
    -E "TERM=${TERM:-xterm}")
  [[ "${user}" == root ]] ||
    opts+=(-E XDG_RUNTIME_DIR=/run/user/1000 -E DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus)
  if [[ -t 0 && -t 1 ]]; then
    podman exec -it -w "${dir}" "${name}" systemd-run --pty "${opts[@]}" "$@"
  else
    podman exec -i -w "${dir}" "${name}" systemd-run --pipe "${opts[@]}" "$@"
  fi
}

cmd_run() {
  local host="${1:-}" user="${OPERATOR}"
  need_host "${host}"
  shift
  [[ "${1:-}" == --root ]] && { user=root; shift; }
  [[ "${1:-}" == -- ]] && shift
  (($#)) || die "run needs a command: tests/sandbox.sh run ${host} ./scripts/setup.sh"
  need_running "${host}"
  in_box "$(box "${host}")" "${user}" "${CHECKOUT}/${host}" "$@"
}

cmd_shell() {
  local host="${1:-}" user="${OPERATOR}"
  need_host "${host}"
  [[ "${2:-}" == --root ]] && user=root
  need_running "${host}"
  in_box "$(box "${host}")" "${user}" "${CHECKOUT}/${host}" /bin/bash -l
}

# The images HOST's box would pull, as its setup's stack step lists them from
# its .env and COMPOSE_PROFILES, and every upstream image its Dockerfiles
# build from, pulled here, where a box made with --images reads them.
cmd_pull() {
  local host="${1:-}" name images=() image pulled=0 had=0
  need_host "${host}"
  need_running "${host}"
  name="$(box "${host}")"
  mapfile -t images < <({
    in_box "${name}" "${OPERATOR}" "${CHECKOUT}/${host}" python3 -I ../tools/quadlet.py config . --images --pulled </dev/null
    (cd "${ROOT}" && git ls-files -z "${host}/*Dockerfile" | xargs -0 -r grep -h -o -E '^FROM [^ ]+@sha256:[0-9a-f]{64}' | cut -d' ' -f2)
  } | sort -u)
  ((${#images[@]})) || die "${name} lists no images: run its setup's env step first, or check its .env."
  for image in "${images[@]}"; do
    if podman image exists "${image}"; then
      had=$((had + 1))
    else
      podman pull -q "${image}" >/dev/null || die "Could not pull ${image}"
      pulled=$((pulled + 1))
    fi
  done
  echo "${#images[@]} images for ${host}: ${pulled} pulled, ${had} here already."
}

copy_volume() {
  podman volume rm -f "$2" >/dev/null 2>&1
  podman volume create --label "estate.sandbox.volume=$2" "$2" >/dev/null &&
    podman run --rm --privileged --network none --entrypoint cp -v "$1:/from:ro" -v "$2:/to" "${IMAGE}" -a /from/. /to/
}

cmd_snapshot() {
  local host="${1:-}" name="${2:-}" b snap was=0 v
  need_host "${host}"
  need_name "${name}"
  need_box "${host}"
  b="$(box "${host}")"
  snap="${SNAPSHOTS}:${host}-${name}"
  running "${b}" && { was=1; podman stop -t 120 "${b}" >/dev/null; }
  podman commit -q \
    --change "LABEL estate.sandbox.snapshot=${host}/${name}" \
    --change "LABEL estate.sandbox.network=$(label "${b}" estate.sandbox.network)" \
    --change "LABEL estate.sandbox.images=$(label "${b}" estate.sandbox.images)" \
    "${b}" "${snap}" >/dev/null || die "Could not commit ${b}."
  # A copy that fails leaves no snapshot behind: restore would put its empty
  # or partial volume over the box's.
  while IFS= read -r v; do
    v="${v%%:*}"
    copy_volume "${v}" "${v}.${name}" && continue
    podman rmi "${snap}" >/dev/null 2>&1
    while IFS= read -r w; do podman volume rm -f "${w%%:*}.${name}" >/dev/null 2>&1; done < <(volumes "${host}")
    [[ ${was} -eq 1 ]] && start_box "${host}"
    die "Could not copy ${v}, so no snapshot ${host}/${name} was kept."
  done < <(volumes "${host}")
  echo "Snapshot ${host}/${name}: ${snap}, with the box's volumes beside it."
  [[ ${was} -eq 1 ]] && { start_box "${host}" || exit 1; }
  return 0
}

cmd_restore() {
  local host="${1:-}" name="${2:-}" b snap v
  need_host "${host}"
  need_name "${name}"
  b="$(box "${host}")"
  snap="${SNAPSHOTS}:${host}-${name}"
  podman image exists "${snap}" || die "No snapshot ${host}/${name}: tests/sandbox.sh ls"
  while IFS= read -r v; do
    podman volume exists "${v%%:*}.${name}" ||
      die "Snapshot ${host}/${name} holds no copy of ${v%%:*}, so the box is left as it is: tests/sandbox.sh forget ${host} ${name}"
  done < <(volumes "${host}")
  podman rm -f -t 120 "${b}" >/dev/null 2>&1
  while IFS= read -r v; do
    v="${v%%:*}"
    copy_volume "${v}.${name}" "${v}" || die "Could not put ${v} back."
  done < <(volumes "${host}")
  make_box "${host}" "${snap}" "$(image_label "${snap}" estate.sandbox.network)" \
    "$(image_label "${snap}" estate.sandbox.images)" || die "Could not make ${b} from ${snap}."
  start_box "${host}" || die "${b} did not start: podman logs ${b}"
  echo "${b} is back as snapshot ${host}/${name} left it."
}

cmd_forget() {
  local host="${1:-}" name="${2:-}" v
  need_host "${host}"
  need_name "${name}"
  podman rmi "${SNAPSHOTS}:${host}-${name}" >/dev/null || die "No snapshot ${host}/${name}."
  while IFS= read -r v; do podman volume rm -f "${v%%:*}.${name}" >/dev/null; done < <(volumes "${host}")
  echo "Forgot snapshot ${host}/${name}."
}

cmd_ls() {
  local built
  if podman image exists "${IMAGE}"; then
    built="$(podman image inspect -f '{{.Created.Format "2006-01-02 15:04"}}' "${IMAGE}")"
    if [[ "$(image_label "${IMAGE}" estate.sandbox.source)" == "$(source_id)" ]]; then
      echo "Image  ${IMAGE}, built ${built} from the files as they are"
    else
      echo "Image  ${IMAGE}, built ${built} from other files: tests/sandbox.sh build"
    fi
  else
    echo "Image  none yet: tests/sandbox.sh build"
  fi
  echo "Boxes"
  podman ps -a --filter label=estate.sandbox.host --format \
    '  {{.Names}}	{{.State}}	{{index .Labels "estate.sandbox.network"}}	images {{index .Labels "estate.sandbox.images"}}'
  echo "Snapshots"
  podman images --filter label=estate.sandbox.snapshot --format \
    '  {{index .Labels "estate.sandbox.snapshot"}}	{{.CreatedSince}}	{{.Size}}'
}

cmd_down() {
  need_host "${1:-}"
  need_box "$1"
  podman stop -t 120 "$(box "$1")" >/dev/null && echo "$(box "$1") is stopped, its volumes and snapshots kept."
}

cmd_rm() {
  local v
  need_host "${1:-}"
  podman rm -f -t 120 "$(box "$1")" >/dev/null 2>&1
  while IFS= read -r v; do podman volume rm -f "${v%%:*}" >/dev/null 2>&1; done < <(volumes "$1")
  echo "Removed $(box "$1") and its volumes. Its snapshots are kept: tests/sandbox.sh ls"
}

# tests/validate.sh --strict in a box of its own, on the working tree
# mounted read-only, with what CI adds: keepalived's health script where
# keepalived -t looks for it, and its account. The images the gateway's
# validate.sh compares its socket proxy's template and CrowdSec's start.sh with
# are pulled into this machine's store first, which the box reads, so the box
# needs no network.
# Like CI's runner, the box has an eth0 at none of the hosts' addresses, one
# of the documentation's (RFC 5737): a host's validate.sh asks the kernel it
# runs on about that host only where it finds the host's own address.
cmd_check() {
  local runs=("$@") name=estate-sb-check vol=estate-sb-check-containers cfg images image rc
  podman image exists "${IMAGE}" || die "No box image yet: tests/sandbox.sh build"
  podman rm -f "${name}" >/dev/null 2>&1
  podman volume rm -f "${vol}" >/dev/null 2>&1
  podman create -q --name "${name}" --hostname check --privileged --systemd=always --network none \
    -v "${vol}:/var/lib/containers" -v "$(graphroot):/var/lib/estate-sandbox/images:ro" \
    -v "${ROOT}:/tree:ro" "${IMAGE}" >/dev/null || die "Could not make ${name}."
  cfg="$(mktemp)"
  printf 'BOX_HOST=check\nBOX_NETWORK=isolated\nBOX_ADDRESS=198.51.100.10/24\nBOX_ROUTER=198.51.100.1\nBOX_IMAGES=1\n' >"${cfg}"
  podman cp "${cfg}" "${name}:/etc/estate-sandbox/box.env"
  rm -f -- "${cfg}"
  podman start "${name}" >/dev/null && booted "${name}" >/dev/null
  images="$(podman exec "${name}" bash -c '
    git config --global --add safe.directory /tree
    work="$(mktemp -d)"
    (cd /tree && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar -xf - -C "${work}"
    cp /tree/tests/fixtures/gateway.env "${work}/gateway/.env"
    python3 -I "${work}/tools/quadlet.py" config "${work}/gateway" --profile "*" --images | grep -E "/(docker-socket-proxy|crowdsec):" | sort -u')"
  while IFS= read -r image; do
    if [[ -n "${image}" ]] && ! podman image exists "${image}"; then
      podman pull -q "${image}" >/dev/null || echo "note  could not pull ${image}: the gateway's runs will say its check did not run"
    fi
  done <<<"${images}"
  podman exec "${name}" bash -c '
    install -D -m 0755 /tree/gateway/config/static/keepalived/dns-health.sh /etc/keepalived/dns-health.sh
    id keepalived_script >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin keepalived_script
    git config --global --add safe.directory /tree
    cd /tree && tests/validate.sh --strict "$@"' check "${runs[@]}"
  rc=$?
  podman rm -f -t 10 "${name}" >/dev/null 2>&1
  podman volume rm -f "${vol}" >/dev/null 2>&1
  return "${rc}"
}

main() {
  local cmd="${1:-}"
  case "${cmd}" in
    "" | -h | --help | help) usage; exit 0 ;;
  esac
  shift
  command -v podman >/dev/null || die "Podman is not installed here."
  [[ "$(id -u)" -eq 0 ]] || die "Run it as root (sudo tests/sandbox.sh ${cmd} $*): a box is a privileged container of root's Podman."
  case "${cmd}" in
    build) cmd_build ;;
    up) cmd_up "$@" ;;
    sync) cmd_sync "$@" ;;
    run) cmd_run "$@" ;;
    shell) cmd_shell "$@" ;;
    pull) cmd_pull "$@" ;;
    snapshot) cmd_snapshot "$@" ;;
    restore) cmd_restore "$@" ;;
    forget) cmd_forget "$@" ;;
    ls) cmd_ls ;;
    down) cmd_down "$@" ;;
    rm) cmd_rm "$@" ;;
    check) cmd_check "$@" ;;
    *) echo "Unknown command: ${cmd}" >&2; usage >&2; exit 2 ;;
  esac
}

main "$@"
