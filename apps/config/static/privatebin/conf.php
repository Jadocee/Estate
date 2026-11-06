;<?php http_response_code(403); /*
; PrivateBin's configuration, mounted read-only at /srv/cfg/conf.php
; (stacks/extras.yaml). The first line stops PHP serving this file should it
; ever be reached as a page. Only what differs from the pinned release's
; defaults is set (lib/Configuration.php at 2.1.1); with a file present,
; PrivateBin answers every request with an error unless [main], [model] and
; [model_options] are in it, so those three are here whatever they hold.

[main]
; No identicon beside a comment. PrivateBin derives it from the poster's
; address and a salt kept in the data directory, and with the header below
; that address is each member's own device; the salt is in every backup, and
; with it the icons give the addresses back.
icon = "none"

; PrivateBin refuses a new comment whose encryption does not seal in the IDs
; of its document and of the comment it answers, and the page skips one
; sealed for somewhere else, so no copy of a comment can be posted to
; another document or under another comment (lib/Model/Comment.php and
; js/privatebin.js at 2.1.1). Every page this instance serves seals both
; from 2.1.1; comments made before, without them, still show.
discussionrequireauthenticatedids = true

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
