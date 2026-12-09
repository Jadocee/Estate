#!/bin/sh
# tests/sandbox.sh serve: a box's curl, a stand-in for some downloads
# A URL tests/sandbox.sh serve gave a file for is answered from that file, to
# the file -o or --output names or to standard output, and the answer logged.
# Every other call is curl's own. The box's PATH finds it before curl. A log
# it cannot write fails nothing.
served=/var/lib/estate-sandbox/served
log=/var/log/estate-sandbox-served.log
out="" url="" src="" prev=""
for a in "$@"; do
  case "${prev}" in -o | --output) out="${a}" ;; esac
  case "${a}" in --output=*) out="${a#--output=}" ;; esac
  if [ -z "${src}" ]; then
    key="$(awk -v u="${a}" '$2 == u { print $1; exit }' "${served}/index" 2>/dev/null)"
    [ -n "${key}" ] && url="${a}" src="${served}/${key}"
  fi
  prev="${a}"
done
[ -n "${src}" ] || exec /usr/bin/curl "$@"
[ "${out}" = - ] && out=""
if [ -n "${out}" ]; then
  cat "${src}" >"${out}" || exit 23
else
  cat "${src}" || exit 23
fi
[ -w "${log}" ] && echo "$(date -Is) ${url}" >>"${log}"
exit 0
