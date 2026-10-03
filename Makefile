SHELL := /bin/bash
COMPOSE := docker compose

.PHONY: help setup reload validate up down restart render logs ps pull update backup restore drill \
        backup-push check-tags cache-report schedule adguard-filters smoke client-env \
        inventory inventory-baseline \
        ban unban decisions dmz bouncer clean invite monitors \
        failover handover reclaim failover-status standby-sync

help:
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

setup: ## Install or resume the whole gateway (scripts/setup.sh --list for steps)
	@./scripts/setup.sh

# setup.sh's own order with the install-only steps left out, so the order stays
# in one place. RENUMBER=1 also moves wg-easy's peers to WG_SUBNET, which breaks
# every configuration they imported.
reload: ## Apply a changed .env to the running gateway: containers, wg-easy, firewall, host units
	@./scripts/setup.sh --reload $(if $(filter 1,$(RENUMBER)),--renumber)

validate: ## Pre-flight checks: variables, rendering, Compose, nftables, invariants
	@./scripts/validate.sh

up: validate ## Start the full stack
	$(COMPOSE) up -d

# Each of these applies configuration too, re-rendering it or installing units
# from .env, so each passes the same gate as up.
render restart update schedule: validate

down: ## Stop the stack, leaving volumes intact
	$(COMPOSE) down

# DNS_VIP moves to the standby first when it answers, so recreating AdGuard
# costs the LAN nothing. A refused handover is printed and the restart goes on.
# The reclaim is an EXIT trap in the same shell, so the flag is cleared when the
# restart fails, is interrupted, or loses its terminal, or this Pi would stay
# demoted after it recovered. With failover off both calls say so and return.
RECLAIM_ON_EXIT := trap 'trap "" INT TERM HUP; sudo ./scripts/failover-ctl.sh reclaim || echo "The handover flag may still be 1: make reclaim" >&2' EXIT; trap 'exit 130' INT TERM HUP
restart: ## Recreate every service; DNS moves to a healthy standby meanwhile, if failover is on
	@$(RECLAIM_ON_EXIT); sudo ./scripts/failover-ctl.sh handover || true; \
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

invite: ## A one-use link that adds someone to the household: make invite [FOR=name] [DAYS=7]
	@./scripts/invite.sh $(if $(FOR),--for $(FOR)) $(if $(DAYS),--days $(DAYS))

monitors: ## Make Uptime Kuma hold exactly the monitors in config/templates/uptime-kuma (CHECK=1 compares only)
	@./scripts/uptime-kuma.sh $(if $(filter 1,$(CHECK)),--check)

client-env: ## Print the addressing a LAN client needs to run scripts/client-check.sh (nothing secret)
	@./scripts/client-check.sh --print-env

inventory: ## Who is on the LAN, what it grants them, and what has appeared since the baseline
	@sudo ./scripts/lan-inventory.sh

inventory-baseline: ## Record the current LAN membership as the baseline (FORCE=1 records it with a source down)
	@sudo ./scripts/lan-inventory.sh --baseline $(if $(filter 1,$(FORCE)),--force)

check-tags: ## Report which pinned images have moved on upstream
	@./scripts/check-tags.sh

# The sync service sits behind a profile, so a plain pull would leave its
# image to be fetched inside the timer's five-minute window. A --profile
# replaces COMPOSE_PROFILES rather than adding to it, so the DDNS updater's is
# named too.
pull: ## Fetch newer images without applying them
	$(COMPOSE) --profile standby-sync --profile ddns pull

update: pull ## Pull and apply newer images, then prune; DNS moves to a healthy standby meanwhile, if failover is on
	@$(RECLAIM_ON_EXIT); sudo ./scripts/failover-ctl.sh handover || true; \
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

failover: ## Install keepalived if DNS_VIP and STANDBY_LAN_IP are set, or remove it if they are empty
	@sudo ./scripts/failover-setup.sh

handover: ## Hand DNS_VIP to the standby for maintenance, if it answers (FORCE=1 overrides)
	@sudo $(if $(FORCE),FORCE=$(FORCE)) ./scripts/failover-ctl.sh handover

reclaim: ## Take DNS_VIP back from the standby after maintenance
	@sudo ./scripts/failover-ctl.sh reclaim

failover-status: ## Who holds DNS_VIP, the handover flag, and whether the standby answers
	@sudo ./scripts/failover-ctl.sh status

standby-sync: ## Push AdGuard settings to the standby now and verify (FORCE=1 overrides standby-side edits)
	@if [ "$(FORCE)" = "1" ]; then \
	  sudo FORCE=1 ./scripts/standby-sync.sh; \
	else \
	  sudo systemctl start gateway-standby-sync.service || \
	    { echo "Failed, or not installed. See: journalctl -u gateway-standby-sync.service -n 60" >&2; exit 1; }; \
	fi

schedule: ## Install log rotation, pruning, the nightly backup, weekly drill, standby sync and heartbeat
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
