SHELL := /bin/bash

.PHONY: help setup purge reinstall packages reload validate run status logs pull smoke firewall firewall-check proxmox-firewall

help:
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

setup: ## Install or resume everything (scripts/setup.sh --list for the steps)
	@./scripts/setup.sh

packages: ## Podman and Debian's other packages at their floors
	@./scripts/setup.sh --only packages

reload: ## Apply a changed .env or checkout: host, firewall, image, timers
	@./scripts/setup.sh --reload

validate: ## Pre-flight checks: .env, the firewall, compose.yaml, the schedule
	@./scripts/validate.sh

# The unit the timer starts, so a run by hand is the weekly run: the same
# environment, one at a time, and its failure reported the same way.
run: ## Run Renovate now, as the Monday timer does, and show its log
	@sudo systemctl start renovate-run.service; rc=$$?; \
	  sudo journalctl -u renovate-run.service -o cat --no-pager \
	    _SYSTEMD_INVOCATION_ID="$$(systemctl show -p InvocationID --value renovate-run.service)" | tail -n 60; \
	  exit $$rc

status: ## When Renovate runs next, and how its last run ended
	@systemctl list-timers 'renovate-*' --no-pager
	@systemctl status renovate-run.service --no-pager --lines=0 || true

logs: ## Renovate's last run, whole
	@sudo journalctl -u renovate-run.service -o cat --no-pager \
	  _SYSTEMD_INVOCATION_ID="$$(systemctl show -p InvocationID --value renovate-run.service)"

pull: ## Pull Renovate's image as compose.yaml pins it, as the account renovate
	@./scripts/setup.sh --only pull

smoke: ## Prove the VM is ready for its next run
	@sudo ./scripts/smoke.sh

firewall: ## Re-render and apply the VM firewall (reverts unless kept)
	@sudo ./scripts/firewall.sh

firewall-check: ## Compare the firewall loaded now and at the next boot with what .env renders
	@sudo ./scripts/firewall.sh --check

proxmox-firewall: ## Print the firewall Proxmox keeps around this VM, for /etc/pve/firewall/<vmid>.fw
	@./scripts/proxmox-firewall.sh

# The install removed and made again, as the gateway's make purge and make
# reinstall do for the Pi (../tools/reinstall.sh). Renovate's cache goes, and
# the next run fills it again.
purge: ## Stop, then remove what the install made, keeping .env (YES=1)
	@../tools/reinstall.sh . purge $(if $(filter 1,$(YES)),--yes)

reinstall: ## Purge, then install again from nothing (YES=1)
	@../tools/reinstall.sh . reinstall $(if $(filter 1,$(YES)),--yes)
