SHELL := /bin/bash
COMPOSE := docker compose

.PHONY: help setup validate up down restart render logs ps pull update backup restore drill \
        backup-push check-tags cache-report schedule adguard-filters smoke client-env \
        inventory inventory-baseline \
        ban unban decisions dmz bouncer clean

help:
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

setup: ## Install or resume the whole gateway (scripts/setup.sh --list for steps)
	@./scripts/setup.sh

validate: ## Pre-flight checks: variables, rendering, Compose, nftables, invariants
	@./scripts/validate.sh

up: validate ## Start the full stack
	$(COMPOSE) up -d

down: ## Stop the stack, leaving volumes intact
	$(COMPOSE) down

restart: ## Recreate every service
	$(COMPOSE) up -d --force-recreate

render: ## Re-render configuration after editing a template
	$(COMPOSE) up -d --force-recreate config-render traefik squid vector crowdsec

logs: ## Follow logs for all services
	$(COMPOSE) logs -f --tail=100

ps: ## Show service status and health
	$(COMPOSE) ps

adguard-filters: ## Apply the default blocklists to AdGuard Home (idempotent)
	@./scripts/adguard-filters.sh

cache-report: ## Show who is using Squid and what the cache is actually saving
	@./scripts/cache-report.sh

smoke: ## Prove the running deployment works: containers, DNS, certs, bouncer (not chains — see client-env)
	@./scripts/smoke.sh

client-env: ## Print the addressing a LAN client needs to run scripts/client-check.sh (nothing secret)
	@./scripts/client-check.sh --print-env

inventory: ## Who is on the LAN, what it grants them, and what has appeared since the baseline
	@sudo ./scripts/lan-inventory.sh

inventory-baseline: ## Record the current LAN membership as the baseline to compare against
	@sudo ./scripts/lan-inventory.sh --baseline

check-tags: ## Report which pinned images have moved on upstream
	@./scripts/check-tags.sh

pull: ## Fetch newer images without applying them
	$(COMPOSE) pull

update: pull ## Pull and apply newer images, then prune
	$(COMPOSE) up -d
	docker image prune -f

backup: ## Snapshot volumes, Postgres and a checksummed manifest
	@sudo ./scripts/backup.sh

backup-push: ## Copy the newest backup off the device, encrypted (needs BACKUP_OFFBOX_REMOTE)
	@sudo ./scripts/backup-push.sh

drill: ## Prove the newest backup restores, without touching the gateway
	@sudo ./scripts/restore.sh --drill

restore: ## Restore a backup: make restore FROM=/srv/backup/gateway/20260101-030000
	@sudo ./scripts/restore.sh --from $(FROM)

dmz: ## Apply VLAN and firewall policy (auto-reverts after 120s)
	@sudo ./scripts/dmz-setup.sh

bouncer: ## Install the host CrowdSec firewall bouncer (nftables)
	@sudo ./scripts/bouncer-setup.sh

schedule: ## Install log rotation, pruning, the nightly backup and weekly drill
	@sudo ./scripts/schedule.sh

decisions: ## List active CrowdSec bans
	$(COMPOSE) exec crowdsec cscli decisions list

ban: ## Ban an address: make ban IP=203.0.113.10 [DURATION=24h]
	$(COMPOSE) exec crowdsec cscli decisions add --ip $(IP) --duration $(or $(DURATION),24h)

unban: ## Remove a ban: make unban IP=203.0.113.10
	$(COMPOSE) exec crowdsec cscli decisions delete --ip $(IP)

clean: ## Remove stopped containers and dangling images
	docker container prune -f
	docker image prune -f
