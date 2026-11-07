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
