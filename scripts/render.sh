#!/bin/sh
set -eu

SRC=/templates
OUT=/out

substitute() {
  sed \
    -e "s|\${DOMAIN}|${DOMAIN}|g" \
    -e "s|\${ACME_EMAIL}|${ACME_EMAIL}|g" \
    -e "s|\${LAN_SUBNET}|${LAN_SUBNET}|g" \
    -e "s|\${PI_LAN_IP}|${PI_LAN_IP}|g" \
    -e "s|\${WG_SUBNET}|${WG_SUBNET}|g" \
    -e "s|\${PROXMOX_HOST}|${PROXMOX_HOST}|g" \
    -e "s|\${VM_APPS_HOST}|${VM_APPS_HOST}|g" \
    -e "s|\${VM_MEDIA_HOST}|${VM_MEDIA_HOST}|g" \
    -e "s|\${CROWDSEC_BOUNCER_KEY}|${CROWDSEC_BOUNCER_KEY}|g" \
    -e "s|\${LAN_IF}|${LAN_IF}|g" \
    -e "s|\${ROUTER_IP}|${ROUTER_IP}|g" \
    -e "s|\${DMZ_IF}|${DMZ_IF}|g" \
    -e "s|\${DMZ_SUBNET}|${DMZ_SUBNET}|g" \
    -e "s|\${DMZ_PI_IP}|${DMZ_PI_IP}|g" \
    -e "s|\${DMZ_WEB_HOST}|${DMZ_WEB_HOST}|g" \
    -e "s|\${DMZ_API_HOST}|${DMZ_API_HOST}|g" \
    "$1"
}

find "$SRC" -type f -name '*.tmpl' | while IFS= read -r tmpl; do
  rel="${tmpl#"$SRC"/}"
  dest="$OUT/${rel%.tmpl}"
  mkdir -p "$(dirname "$dest")"
  substitute "$tmpl" > "$dest"
  printf 'rendered %s\n' "$dest"
done
