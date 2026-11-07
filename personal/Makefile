SHELL := /bin/bash
COMPOSE := docker compose

.PHONY: help setup packages reload validate up down restart pull update logs ps smoke \
        backup backup-push backup-verify drill restore firewall firewall-check proxmox-firewall check-tags \
        household household-check settle mirror feeds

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

up: validate ## Start everything COMPOSE_PROFILES enables
	$(COMPOSE) up -d --remove-orphans

down: ## Stop the stack, keeping all state
	$(COMPOSE) down

restart: validate ## Recreate every container
	$(COMPOSE) up -d --force-recreate --remove-orphans

pull: ## Pull the pinned images
	$(COMPOSE) pull

build: ## Pull the images made here, Wallos's and the household job's when jobs is on, from the estate's registry, or build them
	@if [ -x ../tools/images.sh ]; then ../tools/images.sh .; else $(COMPOSE) build; fi

update: validate pull build ## Pull and build, then recreate whatever changed
	$(COMPOSE) up -d --remove-orphans

logs: ## Follow every container's logs
	$(COMPOSE) logs -f --tail=100

ps: ## Service status and health
	$(COMPOSE) ps

smoke: ## Prove the running stack works and does not leak
	@sudo ./scripts/smoke.sh

# backup.sh creates BACKUP_DEST root-owned at 0700, so the drill needs root to
# read what the nightly timer writes.
backup: ## Back up CONFIG_ROOT now
	@sudo ./scripts/backup.sh

backup-push: ## Copy the newest backup off the VM, encrypted (needs BACKUP_OFFBOX_REMOTE)
	@sudo ./scripts/backup-push.sh

backup-verify: ## Read the newest off-box copy back and check it is what left
	@test -x ../tools/offbox-verify.sh || { echo "tools/ is not checked out beside this directory: git sparse-checkout add tools" >&2; exit 1; }
	@sudo ../tools/offbox-verify.sh .

drill: ## Prove the newest backup restores, touching nothing live
	@sudo ./scripts/restore.sh --drill

restore: ## Restore ARCHIVE=/path/to/personal-*.tar.gz over CONFIG_ROOT
	@test -n "$(ARCHIVE)" || { echo "usage: make restore ARCHIVE=..."; exit 2; }
	@sudo ./scripts/restore.sh "$(ARCHIVE)"

firewall: ## Re-render and apply the VM firewall (reverts unless kept)
	@sudo ./scripts/firewall.sh

firewall-check: ## Compare the firewall loaded now and at the next boot with what .env renders
	@sudo ./scripts/firewall.sh --check

proxmox-firewall: ## Print the firewall Proxmox keeps around this VM, for /etc/pve/firewall/<vmid>.fw
	@./scripts/proxmox-firewall.sh

check-tags: ## Report pinned images that have moved on upstream
	@./scripts/check-tags.sh

# The household job runs as the stack's account through Compose, like up, so
# none of these needs root. Building is cheap once the layers are cached, and
# makes converge run on the image the lock file describes.
household: ## Build the household job if needed, then converge both budgets on the shared model
	@./scripts/household.sh build
	@./scripts/household.sh converge

household-check: ## Report where either budget has drifted from the shared model, changing nothing
	@./scripts/household.sh check

settle: ## Say who owes whom, from both IOU accounts, and whether they agree
	@./scripts/household.sh balance

# DRY_RUN=1 reports what the run would add, change and delete, and writes
# nothing.
mirror: ## Split what the rules left whole, then mirror each partner's shares into the other's IOU account, now
	@./scripts/household.sh mirror $(if $(DRY_RUN),--dry-run)

# Up's feed alone: fetch each fed partner's settled Up transactions, then
# import them. DRY_RUN=1 fetches, says what the import would add, and imports
# nothing, leaving the files for the next run.
feeds: ## Fetch each fed partner's Up transactions and import them into their budget, now
	@./scripts/household.sh feeds $(if $(DRY_RUN),--dry-run)
