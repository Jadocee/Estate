# shellcheck shell=bash
# trusted_admin's LAN half, which gateway.nft takes as TRUSTED_ADMIN_LAN and
# .env never holds: LAN_SUBNET, or ADMIN_SUBNET once TRUSTED_ADMIN_NARROW=1
# (AGENTS.md §5). Sourced, never executed, by every script that renders
# nftables, so none of them renders a set dmz-setup.sh would not load, and by
# those that render traefik for admin_peers below. Kept out of lib.sh, which
# is byte-identical with the standby's.
trusted_admin_lan() {
  case "${TRUSTED_ADMIN_NARROW:-}" in
    ""|0) export TRUSTED_ADMIN_LAN="${LAN_SUBNET:-}" ;;
    1)    export TRUSTED_ADMIN_LAN="${ADMIN_SUBNET:-}" ;;
    *)    unset TRUSTED_ADMIN_LAN
          echo "TRUSTED_ADMIN_NARROW is '${TRUSTED_ADMIN_NARROW}': 1 narrows trusted_admin, 0 or nothing does not." >&2
          return 1 ;;
  esac
}

# admin-only's second range, which middlewares.yaml takes as ADMIN_PEERS and
# .env never holds: WG_ADMIN_SUBNET, the administrators' WireGuard devices, or
# with none ADMIN_SUBNET again, so no peer reaches chain-admin. config-render
# gets it from Compose, spelt the same way in stacks/core.yaml, and validate.sh
# holds the two equal. This is for the scripts that render traefik on the host.
admin_peers() {
  export ADMIN_PEERS="${WG_ADMIN_SUBNET:-${ADMIN_SUBNET:-}}"
}
