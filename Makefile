# Makefile for Doctrine Deadlock Retry Bundle
# All dev targets use the root docker-compose.yml.

COMPOSE_FILE := docker-compose.yml
# Prefer Compose V2 plugin (GitHub Actions / modern Docker Desktop); fall back to docker-compose V1 (REQ-MAKE-010).
# Always invoke via $(call dc,...) so Make routes through the shell — direct execve of the WSL
# Docker Desktop CLI symlink fails with "Permission denied" (EACCES).
COMPOSE_BIN := $(shell docker compose version >/dev/null 2>&1 && echo "docker compose" || echo "docker-compose")
dc = $(SHELL) -c '$(COMPOSE_BIN) -f $(COMPOSE_FILE) $(1)'
SERVICE_PHP := php

.PHONY: test-db test-with-db test-coverage-with-db ensure-up coverage-check help up down down-dev build shell install assets test test-coverage coverage-php-percent cs-check cs-fix qa clean release-check release-check-demos demo-smoke composer-sync rector rector-dry phpstan igor update validate setup-hooks check-no-cursor-coauthor check-open-prs strip-cursor-coauthor-from-history

help:
	@echo "Doctrine Deadlock Retry Bundle - Development Commands"
	@echo ""
	@echo "Usage: make <target>"
	@echo ""
	@echo "Targets:"
	@echo "  up              Start Docker container"
	@echo "  down            Stop Docker container"
	@echo "  down-dev        Stop root compose (dev) and remove orphans"
	@echo "  build           Rebuild Docker image (no cache)"
	@echo "  shell           Open shell in container"
	@echo "  install         Install Composer dependencies"
	@echo "  assets          No-op (no frontend in this bundle)"
	@echo "  test            Run PHPUnit tests"
	@echo "  test-coverage   Run tests with code coverage (fails below 99% lines)"
	@echo "  coverage-check  Run tests with code coverage and fail below 99% lines (REQ-TEST-006)"
	@echo "  test-with-db    Start MySQL 8.4, MariaDB 11.4 and 11.8, PostgreSQL 16 and run the real-database tests"
	@echo "  test-coverage-with-db  Same tests with a text coverage report"
	@echo "  test-db         Alias of test-with-db"
	@echo "  cs-check        Check code style"
	@echo "  cs-fix          Fix code style"
	@echo "  rector          Apply Rector refactoring"
	@echo "  rector-dry      Run Rector in dry-run mode"
	@echo "  phpstan         Run PHPStan static analysis"
	@echo "  igor          Run Igor worker-state audit (REQ-CS-008)"
	@echo "  qa              Run all QA checks (cs-check + test)"
	@echo "  release-check   Pre-release pipeline (includes demo release-verify)"
	@echo "  demo-smoke      Boot demo/symfony8 and assert HTTP 200 (REQ-TEST-011)"
	@echo "  check-open-prs  Fail if unresolved open GitHub PRs remain (REQ-REL-003)"
	@echo ""
	@echo "Demos (Symfony 7/8): make -C demo help"
	@echo "  composer-sync   Validate composer.json and align composer.lock"
	@echo "  clean           Remove vendor and cache"
	@echo "  update          Update composer.lock"
	@echo "  validate        Run composer validate --strict"

build:
	@$(call dc,build --no-cache)

up:
	@$(call dc,build)
	@$(call dc,up -d)
	@echo "Installing dependencies..."
	@$(call dc,exec -T $(SERVICE_PHP) composer install --no-interaction)
	@echo "Container ready."

down:
	@$(call dc,down)

down-dev:
	@$(call dc,down --remove-orphans)

shell:
	@$(call dc,exec $(SERVICE_PHP) sh)

install: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer install)
	@echo "Dependencies installed."

ensure-up:
	@if ! $(call dc,exec -T $(SERVICE_PHP) true) >/dev/null 2>&1; then \
		echo "Starting container..."; \
		$(call dc,up -d); \
		sleep 3; \
		$(call dc,exec -T $(SERVICE_PHP) composer install --no-interaction); \
	fi

test: ensure-up
	@$(call dc,exec $(SERVICE_PHP) composer test)

# Real deadlock / lock wait / serialization tests (tests/Database): starts the "db" profile servers, runs, stops them.
DB_SERVERS := mysql mariadb mariadb118 postgres
DB_ENV := -e DDRB_MYSQL_URL=mysql://root:root@mysql:3306/ddrb -e DDRB_MARIADB_URL=mysql://root:root@mariadb:3306/ddrb -e DDRB_MARIADB118_URL=mysql://root:root@mariadb118:3306/ddrb -e DDRB_POSTGRES_URL=pgsql://postgres:root@postgres:5432/ddrb
# $(call db-tests,<phpunit options>): keeps the exit code of PHPUnit and always stops the servers.
db-tests = $(call dc,--profile db up -d --wait $(DB_SERVERS)) && { $(call dc,exec -T $(DB_ENV) $(SERVICE_PHP) vendor/bin/phpunit --testsuite Database --fail-on-skipped $(1)); status=$$?; $(call dc,--profile db stop $(DB_SERVERS)); exit $$status; }

test-with-db: ensure-up
	@$(call db-tests,--no-coverage)

test-coverage-with-db: ensure-up
	@$(call db-tests,--coverage-text)

test-db: test-with-db

test-coverage: ensure-up
	@$(call dc,exec $(SERVICE_PHP) composer test-coverage) | tee coverage-php.txt
	./.scripts/php-coverage-percent.sh coverage-php.txt

# test-coverage runs the suite, writes a new coverage.xml and fails below the threshold.
coverage-check: test-coverage

cs-check: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer cs-check)

cs-fix: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer cs-fix)

rector: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer rector)

rector-dry: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer rector-dry)

phpstan: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer phpstan)

qa: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer qa)

update: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer update --no-interaction)

validate: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer validate --strict)


# Run Igor worker-state audit (REQ-CS-008)
igor: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer igor)
release-check: ensure-up check-no-cursor-coauthor check-open-prs composer-sync cs-fix cs-check rector-dry phpstan igor test-coverage release-check-demos

# REQ-TEST-011 — boot demo stack and assert one HTTP 200
demo-smoke:
	@$(MAKE) -C demo/symfony8 up
	@PORT=$$(grep "^PORT=" demo/symfony8/.env 2>/dev/null | cut -d= -f2 | tr -d '\r'); \
	[ -z "$$PORT" ] && PORT=$$(grep "^PORT=" demo/symfony8/.env.example 2>/dev/null | cut -d= -f2 | tr -d '\r'); \
	[ -z "$$PORT" ] && PORT=8018; \
	echo "Smoke GET http://localhost:$$PORT/"; \
	for i in 1 2 3 4 5 6 7 8 9 10; do \
		code=$$(curl -fsS -o /dev/null -w "%{http_code}" --max-time 10 "http://localhost:$$PORT/" 2>/dev/null || true); \
		if [ "$$code" = "200" ]; then echo "demo-smoke OK (HTTP 200)"; exit 0; fi; \
		sleep 3; \
	done; \
	echo "demo-smoke failed: last HTTP $$code"; exit 1

release-check-demos:
	@$(MAKE) -C demo release-verify

composer-sync: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) composer validate --strict)
	@$(call dc,exec -T $(SERVICE_PHP) composer install --no-interaction --prefer-dist)

clean: ensure-up
	@$(call dc,exec -T $(SERVICE_PHP) sh -c "rm -rf vendor .phpunit.cache coverage coverage.xml coverage-php.txt .php-cs-fixer.cache")

assets:
	@echo "No frontend assets in this bundle."

setup-hooks:
	@chmod +x .githooks/pre-commit 2>/dev/null || true
	@chmod +x .githooks/commit-msg 2>/dev/null || true
	@git config core.hooksPath .githooks
	@echo "✅ Git hooks installed (.githooks — includes commit-msg for REQ-GIT-001)."

# REQ-MAKE-008: update-deps (REQ-MAKE-008)
BUNDLE_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
# Optional: monorepo helper absent on standalone GitHub Actions checkout (REQ-MAKE-009).
-include $(BUNDLE_ROOT)/../.scripts/Makefile.update-deps.mk

check-no-cursor-coauthor:
	@chmod +x .scripts/check-no-cursor-coauthor.sh
	@./.scripts/check-no-cursor-coauthor.sh HEAD

check-open-prs:
	@chmod +x .scripts/check-open-prs.sh
	@bash .scripts/check-open-prs.sh

strip-cursor-coauthor-from-history:
	@chmod +x .scripts/strip-cursor-coauthor-from-history.sh
	@./.scripts/strip-cursor-coauthor-from-history.sh main
