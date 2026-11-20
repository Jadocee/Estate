# Installing the Renovate VM

## Before you start

- The VM, created as docs/01-proxmox.md, section 1, says, with Debian 13 on
  it and its fixed address.
- An account on it that can sudo, with your SSH key, which runs every step
  below. It must be in the `docker` group once Docker is installed, which
  is root's equal: nothing here grants it for you.
- The repository's owner's GitHub account, to make the token (section 2).

## 1. The checkout

As the other VMs do: a sparse clone of this directory and `tools/`, the
scripts the hosts share, with the root's files, `renovate.json5` among
them.

```bash
sudo mkdir -p /opt/selfhost && sudo chown "$USER": /opt/selfhost
git clone --filter=blob:none --sparse https://github.com/Jadocee/selfhost-gateway.git /opt/selfhost
git -C /opt/selfhost sparse-checkout set renovate tools
cd /opt/selfhost/renovate
```

## 2. The token

Renovate's one secret is a GitHub token that pushes branches and opens pull
requests to `dev`, workflows among them. Make a fine-grained personal access
token, in GitHub's **Settings > Developer settings > Personal access tokens
> Fine-grained tokens > Generate new token**:

- **Resource owner**: the account that owns the repository.
- **Expiration**: a date you will be reminded of; `make smoke` notes the
  token from a month before and fails it from a week before.
- **Repository access**: *Only select repositories*, this one alone.
- **Repository permissions**, as Renovate's own documentation lists them
  at its pin (`lib/modules/platform/github/readme.md`):

  | Permission | Access |
  |---|---|
  | Commit statuses | Read and write |
  | Contents | Read and write |
  | Dependabot alerts | Read-only |
  | Issues | Read and write |
  | Pull requests | Read and write |
  | Workflows | Read and write |

  Metadata, read-only, comes with any of them. Workflows is what lets
  Renovate move the Actions' pins in `.github/workflows/`; without it the
  run fails on that move alone (section 7, item 6). Issues holds the
  Dependency Dashboard, `renovate.json5`'s issue of what waits.

Copy it once, into `.env` below; GitHub shows it no more. For the
workflow's fallback (`../.github/workflows/renovate.yml`), put the same
token, or a second one made the same way, in the repository's **Settings >
Secrets and variables > Actions** as `RENOVATE_TOKEN`.

## 3. Configure and install

```bash
cp .env.example .env && chmod 600 .env
nano .env          # the addresses, RENOVATE_TOKEN, ALERT_URL
make setup
```

`setup.sh --list` gives the steps. The firewall step applies table inet
renovate and asks you to type `keep` within 120 seconds, from the SSH
session it did not cut off; anything else, or nothing, puts the old table
back. Then write Proxmox's file around the VM, as docs/01-proxmox.md,
section 5, says, and `sudo make smoke` again: it fails until that file is
in force.

## 4. The first run

The timer's first run is the coming Monday at 04:47 in Sydney. To see one
now:

```bash
make run        # the same unit the timer starts, then its log
make status     # the next run, and how the last one ended
```

The first run with a new token is worth reading whole, `make logs`: it
opens, or finds, the Dependency Dashboard issue, then proposes each pin
with a release at least three days old, each as a pull request into `dev`.
Nothing merges by itself.

## 5. On the gateway's dashboard

The gateway's admin dashboard shows this VM's runs and what Renovate
proposes, read over SSH every six hours (the gateway's docs/04-services.md,
"Renovate on the dashboard"). Optional, and in three halves:

1. On the Pi, `make renovate-key`, then `make renovate-key SHOW=1`, which
   prints the line to copy.
2. Here, that line as `GATEWAY_STATUS_KEY` in `.env`, then `make reload`:
   the host step gives it to the account `renovate-status`, bound to
   `scripts/status.sh` and nothing else.
3. On the Pi, `VM_RENOVATE_HOST`, this VM's address, and
   `RENOVATE_HOST_KEY`, the first two words of this VM's
   `/etc/ssh/ssh_host_ed25519_key.pub`, then `make reload` there.

`sudo make smoke` here proves the account and the document it prints, and
the gateway's `make smoke` that the Pi reads it. A VM rebuilt has a new host
key, which the Pi then refuses until `RENOVATE_HOST_KEY` is the new one.

## 6. Changing things later

- **A new checkout**, after `git pull`: `make reload`. A merged move of
  Renovate's own pin reaches the VM this way.
- **A new token**, before the old one expires: make it as section 2 says,
  put it in `.env`, and `make smoke`, which asks GitHub whether it is
  accepted; then revoke the old one in GitHub. Nothing needs a restart: the
  next run reads `.env` afresh.
- **The run's time**: `RENOVATE_RUN_AT` in `scripts/lib.sh`, which
  `validate.sh` holds inside Monday's first six hours in Sydney, the hours
  `renovate.json5` gives the week's digest refresh. Move both together, or
  neither.
- **Stopping it**, for a week: `sudo systemctl stop renovate-run.timer`;
  `make smoke` fails until it runs again, and `make reload` restarts it.
