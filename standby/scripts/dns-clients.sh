# shellcheck shell=bash
# Whom AdGuard here answers, which standby.nft takes as DNS_CLIENTS and .env
# never holds: LAN_SUBNET, and with it the gateway's IoT network when
# IOT_SUBNET names one (docs/09-iot.md in the gateway repository). Sourced,
# never executed, by every script that renders nftables, so validate.sh checks
# the set firewall-setup.sh loads. Kept out of lib.sh, which is byte-identical
# with the gateway's.
#
# nft reads an octet with a leading zero as octal and resolves a name, so an
# IOT_SUBNET in any other form would admit a range that is not the router's
# segment: it is refused, not derived. One that overlaps the LAN, nft refuses
# itself, as conflicting intervals of the set.
dns_clients() {
  local o='(0|[1-9][0-9]{0,2})' octet fit=1
  unset DNS_CLIENTS
  if [[ -n "${IOT_SUBNET:-}" ]]; then
    if [[ "${IOT_SUBNET}" =~ ^${o}\.${o}\.${o}\.${o}/(0|[1-9][0-9]?)$ ]] && ((BASH_REMATCH[5] <= 32)); then
      for octet in "${BASH_REMATCH[@]:1:4}"; do
        ((octet < 256)) || fit=0
      done
    else
      fit=0
    fi
    if ((fit == 0)); then
      echo "IOT_SUBNET '${IOT_SUBNET}' is not a dotted-quad network such as 192.168.30.0/24, so AdGuard's grant would fall on another range." >&2
      return 1
    fi
  fi
  export DNS_CLIENTS="${LAN_SUBNET:-}${IOT_SUBNET:+, ${IOT_SUBNET}}"
}
