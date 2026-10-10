;<?php http_response_code(403); /*
; PrivateBin's configuration, mounted read-only at /srv/cfg/conf.php
; (stacks/extras.yaml). The first line stops PHP serving this file should it
; ever be reached as a page. Only what differs from the pinned release's
; defaults is set (lib/Configuration.php at 2.0.6); with a file present,
; PrivateBin answers every request with an error unless [main], [model] and
; [model_options] are in it, so those three are here whatever they hold.

[main]
; No identicon beside a comment. PrivateBin derives it from the poster's
; address and a salt kept in the data directory, and with the header below
; that address is each member's own device; the salt is in every backup, and
; with it the icons give the addresses back.
icon = "none"

[traffic]
; The address the ten-second limit between pastes is kept per. Every request
; arrives from the Pi, the only source the VM's firewall admits, so by the
; connection's address the whole household would share one limit. Traefik
; there deletes any X-Forwarded-For a client sends, since no entry point of
; the gateway's trusts forwarded headers, and writes the address it saw: the
; header cannot be forged from a browser, and nothing but the Pi can reach
; this container to send one.
header = "X_FORWARDED_FOR"

[model]
class = Filesystem

[model_options]
dir = PATH "data"
