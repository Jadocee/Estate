# AGENTS.md

Briefing for any LLM or engineer picking this directory up. Read it before
changing anything. It records what exists and **why**, so that a decision
already argued through is not quietly reverted by a later change optimising
for something else. It follows the conventions of the three VMs'
briefings, apps/AGENTS.md's most of all, the VM it was modelled on.

---

## 1. The goal

Renovate for the whole estate, on a VM of its own on the Proxmox host: once
a week, on Monday morning in Sydney, it reads the repository's
`renovate.json5` and opens or refreshes a pull request into `dev` for each
pin with a release at least three days old. It merges nothing. It replaced
the scheduled GitHub workflow on 2026-11-19, and the workflow stays as a
fallback started by hand (`../.github/workflows/renovate.yml`).

What makes the VM worth its memory is what it holds: a token that pushes to
the branch every host deploys. So nothing else runs here, nothing reaches
the VM but SSH from the Pi and the admin range, and Renovate's container
reaches the resolvers and HTTPS on the internet, and nothing at home.

### Definition of done

- [x] Renovate's image pinned by tag and digest in `compose.yaml`, moved by
      Renovate's own docker-compose manager, the workflow naming none
- [x] One run a week, Monday 04:47 in Sydney in either season, inside the
      hours `renovate.json5` gives the week's digest refresh. `make run`
      the same unit by hand
- [x] The token in `.env` alone, mode 600, passed in the environment of one
      run, never on a command line or in git
- [x] The container with no capability, port, API socket or host file, run
      rootless as the account `renovate`
- [x] The account's egress, by its UID, held to the resolvers' 53 and HTTPS
      to public addresses with home refused first, the VM's own loopback
      among it, nothing forwarded, and SSH from the Pi and the admin range
      alone
- [x] Proxmox's firewall around the VM printed by `make proxmox-firewall`
- [x] The estate's baseline, packages and resources check, as on every host
- [x] A daily smoke test of four things: the token (accepted, allowed to push
      and not about to expire), both firewalls against controls, the timers,
      and the last run
- [ ] A run against GitHub with the operator's token (section 7, item 1)
- [ ] Its memory measured on such a run (section 7, item 2)

---

## 2. Architecture

```mermaid
flowchart LR
  ADMIN(["the Pi and ADMIN_SUBNET"]) -->|"SSH"| VM
  LAN(["any other LAN host"]) -.->|"dropped"| VM

  subgraph VM["the Renovate VM, VM_RENOVATE_HOST"]
    direction LR
    TIMER["renovate-run.timer<br/>Monday 04:47, Sydney"] --> RUN["scripts/run.sh<br/>the token from .env"]
    RUN --> C["Renovate's container<br/>rootless, through pasta, no capability"]
  end

  C -->|"53"| DNS(["DNS_SERVERS"])
  C -->|"HTTPS"| NET(["GitHub, the registries,<br/>the package indexes"])
  C -.->|"dropped"| HOME(["the rest of home"])
```

| Unit | When | What |
|---|---|---|
| `renovate-run.timer` | Monday 04:47 in Sydney | `scripts/run.sh`: one run of `compose.yaml`'s Renovate, then its container is removed |
| `renovate-smoke.timer` | daily, 06:15 | `scripts/smoke.sh` |
| `renovate-health.timer` | every five minutes | `../tools/host-health.sh` |
| `renovate-alert@.service` | on any of their failures, while `ALERT_URL` is set | `scripts/alert.sh` |

`setup.sh` is the install order: packages, preflight, validate, host,
firewall, pull, schedule, smoke. `make reload` repeats all but the last
after a changed `.env` or checkout.

---

## 3. Invariants: do not break these

1. **The token is in `.env` alone**, mode 600, and reaches Renovate in the
   environment of one run: `run.sh` exports it, `compose.yaml` names it as
   a bare key, and the container goes with the run. The clone Renovate
   makes, whose remote carries it, sits on a tmpfs and goes with the
   container too, a run killed partway included (`compose.yaml` cites the
   source). `validate.sh` fails an
   `.env` anyone but its owner can read, a token not shaped as GitHub
   writes one, a `compose.yaml` that names it with a value or keeps the
   clone off its tmpfs, and its value in any file of this directory git
   holds. Nothing puts it on a command line: `smoke.sh` gives it to curl on
   standard input.
2. **Renovate's container holds nothing it does not need**: `cap_drop:
   ALL`, `no-new-privileges`, a PID limit, no port, no privilege, and no
   mount but its cache volume and its clone's tmpfs, so never Podman's API
   socket. `validate.sh` fails each from the stacks' model, as
   `../tools/quadlet.py` reads `compose.yaml`.
3. **One run a week, inside the digest window**: `RENOVATE_RUN_AT` in
   `scripts/lib.sh`, which `schedule.sh` writes into the timer and
   `validate.sh` holds to `renovate.json5`'s timezone and its digest
   group's schedule, and checks with `systemd-analyze` where it can.
4. **One Renovate at a time.** The workflow runs by hand alone, through
   `run.sh` on this `compose.yaml`. `validate.sh` fails it with a schedule,
   an image of its own or another script. `make run` starts the unit, which
   systemd never runs twice at once.
5. **`compose.yaml` is Renovate's one pin**, by tag and digest, moved by
   `renovate.json5`'s docker-compose manager. `validate.sh` fails a manager left
   for `renovate.yml`, and a task after a move that
   `RENOVATE_ALLOWED_COMMANDS` would refuse.
6. **The account reaches the resolvers' 53 and HTTPS on the internet, home
   refused first**. Renovate runs rootless, as `renovate`, `STACK_UID`,
   through pasta, so what its container sends is the account's own sockets:
   the VM's output chain holds that UID to the resolvers' 53, then refuses
   IPv6 and every private address, this VM's loopback among them, then
   allows HTTPS. Nothing is forwarded, and the input chain accepts SSH from
   the Pi and `ADMIN_SUBNET` and nothing else. `validate.sh` holds the
   rendered table to those rules and that order. `smoke.sh` proves them from
   a container of the account's, HTTPS on the internet the control, and
   another port there, the Pi and a resolver's 443 each refused.
7. **Proxmox's firewall around the VM** is the other VMs' file with this
   VM's values: the Pi's SSH and the admin range's SSH and ping in. The
   resolvers, the Pi's 443 and its Squid, and the public internet, listed,
   out. `validate.sh` checks its policies, its closing drops, what it lets
   in, and that no range granted as the internet is home. `smoke.sh` fails
   while the VM can open the Pi's 80.
8. **The estate's baseline, packages and resources check**, as every host
   has them (the root AGENTS.md, section 6): `host-prep.sh` runs
   `tools/host-baseline.sh`, setup's first step `tools/host-packages.sh`,
   and `renovate-health.timer` `tools/host-health.sh`. `smoke.sh` reads all
   three.
9. **A move waits three days, names a digest and waits for a person**:
   `renovate.json5` sets `minimumReleaseAge` at its top, no rule waits less
   than three days, it extends `docker:pinDigests` and
   `helpers:pinGitHubActionDigests`, and nothing in it merges by itself.
   `validate.sh` fails each, and any setting of Renovate's in
   `compose.yaml` beyond those it holds, as `RENOVATE_EXPOSE_ALL_ENV` would
   hand the token to the commands a move runs.

---

## 4. Relationship to the estate

- **The repository.** Renovate reads `renovate.json5` from GitHub, not from
  this checkout, and runs `tools/estate.py` there after each move. The
  checkout supplies what runs it: `compose.yaml`, the scripts and units.
  It is a sparse clone of this directory and `tools/`, with the root's
  files, as every VM's is.
- **The workflow.** `../.github/workflows/renovate.yml` runs the same
  `run.sh` on GitHub's runner, by hand, with `RENOVATE_TOKEN` from the
  repository's secrets, which the operator sets there too if they want the
  fallback to work.
- **The gateway** routes nothing here: this VM serves nothing. It is in the
  gateway's lists of VMs all the same, by `VM_RENOVATE_HOST`, the same in
  both `.env` files: the Pi drops it from its sshd and wg-easy's API, refuses
  it the recovery tools, and Uptime Kuma asks whether its SSH answers. With
  `GATEWAY_STATUS_KEY` set, the gateway's dashboard reads this VM's state
  over SSH, as `renovate-status`, whose one key runs `scripts/status.sh` and
  nothing else (docs/02-install.md, section 5). The VM uses the Pi's DNS, as
  every LAN host does, and may use its Squid for its own packages.
- **Proxmox** holds it as a guest beside the three others (the gateway's
  docs/08-proxmox.md, section 10, and docs/01-proxmox.md here).
- **The dashboard's Updates group** reads no `check-tags.sh` report from
  here: the one pin is Renovate's own, which Renovate proposes itself
  (section 5). Its two Renovate tiles read `status.sh`: the last run, the
  next, and the pull requests open, refreshed from GitHub every six hours by
  `renovate-status.timer`.

---

## 5. Decisions already made: do not silently revert

Each decision, why it stands and what a naive change would break is
[docs/decisions.md](docs/decisions.md), one row each, under this number.
Before changing a component, search that page for its name and read every
row that names it: a change to behaviour a row describes updates that row
in the same commit.

---

## 6. Conventions

- **Comments** convey intent. No narration of what a line obviously does.
- **Australian English** in prose, and the estate's typography (the root
  AGENTS.md, section 5): no dash between clauses, a spaced hyphen
  included, no semicolon, and "section N", never a section sign.
- **The pin** is Renovate's image in `compose.yaml`, by tag and digest. No
  page of current state names its version (`../docs/facts.md` has it).
- **Option names** are verified against the pinned release's source or
  documentation, not memory: the token's permissions against Renovate's
  own list at its pin (docs/02-install.md, section 2).
- **Secrets** come from `.env` only, never `compose.yaml`, a template or a
  script.
- **Scripts**: `setup.sh` is the install order and the only place it
  exists. A script is either a step, a scheduled unit or listed in
  `validate.sh`'s `outside` array.

### Workflow for any change

```bash
make validate     # the gate
make reload
make smoke
```

---

## 7. Known gaps

The known gaps, open and closed, are [docs/gaps.md](docs/gaps.md),
numbered, so a reference to an item of section 7 reads there. Read the open
ones before changing what they name.

---

## 8. What was run, and what it showed

The records of what was run and what it showed are
[docs/records.md](docs/records.md), in the order they were written. New
records go at its end. This file keeps what is true now.
