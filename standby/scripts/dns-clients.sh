# shellcheck shell=bash
# Whom AdGuard here answers, which standby.nft takes as DNS_CLIENTS and .env
# never holds: LAN_SUBNET, with the gateway's IoT network when IOT_SUBNET names
# one and its work network when WORK_SUBNET does (docs/09-iot.md and
# docs/10-work-devices.md in the gateway repository). Sourced, never executed,
# by every script that renders nftables, so validate.sh checks the set
# firewall-setup.sh loads. Kept out of lib.sh, which is byte-identical with the
# gateway's.
#
# nft reads an octet with a leading zero as octal and resolves a name, so a
# range in any other form would admit one that is not the router's segment: it
# is refused, not derived. Ranges that overlap, nft refuses itself, as
# conflicting intervals of the set.
dns_clients() {
  local o='(0|[1-9][0-9]{0,2})' name example octet fit
  unset DNS_CLIENTS
  for name in IOT_SUBNET WORK_SUBNET; do
    [[ -n "${!name:-}" ]] || continue
    fit=1
    if [[ "${!name}" =~ ^${o}\.${o}\.${o}\.${o}/(0|[1-9][0-9]?)$ ]] && ((BASH_REMATCH[5] <= 32)); then
      for octet in "${BASH_REMATCH[@]:1:4}"; do
        ((octet < 256)) || fit=0
      done
    else
      fit=0
    fi
    if ((fit == 0)); then
      example=192.168.30.0/24
      [[ "${name}" == WORK_SUBNET ]] && example=192.168.40.0/24
      echo "${name} '${!name}' is not a dotted-quad network such as ${example}, so AdGuard's grant would fall on another range." >&2
      return 1
    fi
  done
  export DNS_CLIENTS="${LAN_SUBNET:-}${IOT_SUBNET:+, ${IOT_SUBNET}}${WORK_SUBNET:+, ${WORK_SUBNET}}"
}
