# Records — what was run, found and decided

The standby's runs until 2026-11-07 are recorded in the rows of
docs/decisions.md they decided. From then on each is recorded here, at the
end, under the next number.

## 1. Docker and the rest pinned, installed by the packages step — what was run, 2026-11-07

The owner asked for every host's own packages to be pinned to their newest
releases, required, and installed and updated by the hosts themselves. The
standby's `setup.sh` now runs `../tools/host-packages.sh` as its first step,
`packages`: Docker's engine, containerd and plugins at the exact versions
`../tools/host-packages.txt` names, from Docker's Debian repository under the
key committed in `../tools/apt-keys/`, and held there; keepalived, dig,
arping, PyYAML, openssl and the rest at their floors. `make setup` runs it
again, so a pin moved in the repository reaches the Zero at its next run,
which comes before the Pi's reload. `host-prep.sh` no longer prints Docker's
install by hand, its decision row says why the engine is pinned, and
`make smoke` reads `--check`.

Run as the gateway's docs/records.md §7y records, in Debian 13.7 on amd64.
Not run: on the Zero, on arm64 or on Raspberry Pi OS.

## 2. Docker's packages moved with every host's — what was run, 2026-11-13

The owner asked for everything at its newest release. The standby's AdGuard
Home v0.107.80 and Unbound 1.26.2 are still current; its packages moved with
every host's, containerd.io to 2.4.2-4, Buildx to 0.39.0 and Compose to 5.7.1
(`../tools/host-packages.txt`), and its next `make setup` moves them, before
the Pi's reload.

Run as the gateway's docs/records.md §7z records, in Debian 13 on amd64: from
empty, and from the previous pins, each moved in one run and held.
`tests/validate.sh --strict --pull standby` under Compose 5.7.1 in Ubuntu
26.04, as CI now runs it: exit 0, 18 OK, no FAIL.

Not run: on the Zero, on arm64 or on Raspberry Pi OS.
