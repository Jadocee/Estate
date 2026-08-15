SHELL := /bin/bash
COMPOSE := docker compose

.PHONY: help validate up down restart render logs ps pull update backup ban unban decisions dmz clean

help:
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

validate: ## Pre-flight checks: variables, Compose syntax, nftables syntax
	@./scripts/validate.sh

up: validate ## Start the full stack
	$(COMPOSE) up -d

down: ## Stop the stack, leaving volumes intact
	$(COMPOSE) down

restart: ## Recreate every service
	$(COMPOSE) up -d --force-recreate

render: ## Re-render configuration after editing a template
	$(COMPOSE) up -d --force-recreate config-render traefik squid

logs: ## Follow logs for all services
	$(COMPOSE) logs -f --tail=100

ps: ## Show service status and health
	$(COMPOSE) ps

pull: ## Fetch newer images without applying them
	$(COMPOSE) pull

update: pull ## Pull and apply newer images, then prune
	$(COMPOSE) up -d
	docker image prune -f

backup: ## Snapshot volumes, Postgres and .env
	@./scripts/backup.sh

dmz: ## Apply VLAN and firewall policy (auto-reverts after 120s)
	@sudo ./scripts/dmz-setup.sh

decisions: ## List active CrowdSec bans
	$(COMPOSE) exec crowdsec cscli decisions list

ban: ## Ban an address: make ban IP=203.0.113.10 [DURATION=24h]
	$(COMPOSE) exec crowdsec cscli decisions add --ip $(IP) --duration $(or $(DURATION),24h)

unban: ## Remove a ban: make unban IP=203.0.113.10
	$(COMPOSE) exec crowdsec cscli decisions delete --ip $(IP)

clean: ## Remove stopped containers and dangling images
	docker container prune -f
	docker image prune -f
