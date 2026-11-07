SHELL := /bin/bash
COMPOSE := docker compose

.PHONY: help setup packages reload validate up down restart pull build update logs ps smoke heal \
        backup backup-push backup-verify drill restore firewall firewall-check proxmox-firewall check-tags seeding plugins sso dashboard transcode \
        tunnel-key

help:
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

setup: ## Install or resume everything (scripts/setup.sh --list for the steps)
	@./scripts/setup.sh

packages: ## Docker's engine and plugins at their pins, held, and Debian's packages at their floors
	@./scripts/setup.sh --only packages

reload: ## Apply a changed .env: secrets, host, firewall, containers, timers
	@./scripts/setup.sh --reload

validate: ## Pre-flight checks: .env, rendering, firewall, Compose, invariants
	@./scripts/validate.sh

up: validate tunnel-key ## Start everything COMPOSE_PROFILES enables
	@./scripts/homarr.sh --bootstrap
	@./scripts/qui-account.sh
	$(COMPOSE) up -d --remove-orphans

down: ## Stop the stack, keeping all state
	$(COMPOSE) down

# Recreating gluetun recreates its namespace members through depends_on
# restart: true, so the whole namespace moves together.
restart: tunnel-key ## Recreate every container
	@./scripts/homarr.sh --bootstrap
	@./scripts/qui-account.sh
	$(COMPOSE) up -d --force-recreate --remove-orphans

pull: ## Pull the pinned images
	$(COMPOSE) pull

build: ## Pull the images made here (images/) from the estate's registry, or build them
	@if [ -x ../tools/images.sh ]; then ../tools/images.sh .; else $(COMPOSE) build; fi

update: validate tunnel-key pull build ## Pull and build, then recreate whatever changed
	@./scripts/homarr.sh --bootstrap
	@./scripts/qui-account.sh
	$(COMPOSE) up -d --remove-orphans

# gluetun reads its key from the file host-prep.sh writes, which the host step
# of make setup and make reload writes and these targets skip. Missing, Compose
# would remove gluetun and fail to create the next, the tunnel down until then.
tunnel-key:
	@test -f /etc/selfhost-media/wireguard_private_key || { echo "/etc/selfhost-media/wireguard_private_key, gluetun's key, is missing: make reload writes it from .env" >&2; exit 1; }

logs: ## Follow every container's logs
	$(COMPOSE) logs -f --tail=100

ps: ## Service status and health
	$(COMPOSE) ps

smoke: ## Prove the running stack works and does not leak
	@sudo ./scripts/smoke.sh

heal: ## Rejoin namespace members stranded by a gluetun restart
	@sudo ./scripts/heal.sh

# backup.sh creates BACKUP_DEST root-owned at 0700, so the drill needs root to
# read what the nightly timer writes.
backup: ## Back up CONFIG_ROOT now
	@sudo ./scripts/backup.sh

backup-push: ## Copy each new backup off the VM, encrypted (needs BACKUP_OFFBOX_REMOTE)
	@sudo ./scripts/backup-push.sh

backup-verify: ## Read the newest off-box copy back and check it is what left
	@test -x ../tools/offbox-verify.sh || { echo "tools/ is not checked out beside this directory: git sparse-checkout add tools" >&2; exit 1; }
	@sudo ../tools/offbox-verify.sh .

drill: ## Prove the newest backup restores, touching nothing live
	@sudo ./scripts/restore.sh --drill

restore: ## Restore ARCHIVE=/path/to/media-*.tar.gz over CONFIG_ROOT
	@test -n "$(ARCHIVE)" || { echo "usage: make restore ARCHIVE=..."; exit 2; }
	@sudo ./scripts/restore.sh "$(ARCHIVE)"

firewall: ## Re-render and apply the VM firewall (reverts unless kept)
	@sudo ./scripts/firewall.sh

firewall-check: ## Compare the firewall loaded now and at the next boot with what .env renders
	@sudo ./scripts/firewall.sh --check

proxmox-firewall: ## Print the firewall Proxmox keeps around this VM, for /etc/pve/firewall/<vmid>.fw
	@./scripts/proxmox-firewall.sh

seeding: ## Converge qBittorrent's share limit: by default, no seeding
	@./scripts/qbittorrent-seeding.sh

plugins: ## Install and converge Jellyfin's pinned plugins: Intro Skipper
	@sudo ./scripts/jellyfin-plugins.sh

sso: ## Install and converge Jellyfin's sign-in through Authentik
	@sudo ./scripts/jellyfin-sso.sh

dashboard: ## Converge Homarr on config/static/homarr/dashboard.yaml
	@./scripts/homarr.sh

transcode: ## Prove the NVIDIA card inside Jellyfin, then transcode on it
	@./scripts/jellyfin-transcode.sh

check-tags: ## Report pinned images that have moved on upstream
	@./scripts/check-tags.sh
