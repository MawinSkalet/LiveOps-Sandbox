.PHONY: help check-prereqs k6-version test-api test-control tf-validate local-up local-digests local-smoke local-rehearsal local-down dashboard-test dashboard-dev

.DEFAULT_GOAL := help

ifeq ($(OS),Windows_NT)
PWSH := powershell -NoProfile -ExecutionPolicy Bypass

help:
	@echo LiveOps Sandbox - Local Development Targets
	@echo   make check-prereqs   Verify local tools and Docker k6 image
	@echo   make k6-version      Run containerized k6 version check
	@echo   make test-api        Run Go unit tests for apps/demo-api
	@echo   make test-control    Run Go unit tests for apps/control-api
	@echo   make tf-validate     Format-check and validate Terraform roots offline
	@echo   make local-up        Build and start local demo-api and control-api containers
	@echo   make local-digests   Inspect image digests for local stable and candidate builds
	@echo   make local-smoke     Run k6 smoke tests against local containers
	@echo   make local-rehearsal Run Phase 1C control-api auth and lock rehearsal
	@echo   make local-down      Stop and clean up local containers
	@echo   make dashboard-test  Run typecheck, unit tests, and Vite build in apps/dashboard
	@echo   make dashboard-dev   Start Vite dev server for apps/dashboard

check-prereqs:
	$(PWSH) -File scripts/check-prereqs.ps1

k6-version:
	$(PWSH) -File scripts/local-dev.ps1 -Action k6-version

test-api:
	$(PWSH) -File scripts/local-dev.ps1 -Action test-api

test-control:
	$(PWSH) -File scripts/local-dev.ps1 -Action test-control

tf-validate:
	$(PWSH) -File scripts/local-dev.ps1 -Action tf-validate

local-up:
	$(PWSH) -File scripts/local-dev.ps1 -Action up

local-digests:
	$(PWSH) -File scripts/local-dev.ps1 -Action digests

local-smoke:
	$(PWSH) -File scripts/local-dev.ps1 -Action smoke

local-rehearsal:
	$(PWSH) -File scripts/local-dev.ps1 -Action rehearsal

local-down:
	$(PWSH) -File scripts/local-dev.ps1 -Action down

dashboard-test:
	$(PWSH) -File scripts/local-dev.ps1 -Action dashboard-test

dashboard-dev:
	$(PWSH) -File scripts/local-dev.ps1 -Action dashboard-dev

else

help:
	@echo "LiveOps Sandbox - Local Development Targets"
	@echo "  make check-prereqs  Verify local tools and Docker k6 image"
	@echo "  make k6-version     Run containerized k6 version check"
	@echo "  make test-api       Run Go unit tests for apps/demo-api"
	@echo "  make local-up       Build and start local stable and candidate containers"
	@echo "  make local-digests  Inspect image digests for local stable and candidate builds"
	@echo "  make local-smoke    Run k6 smoke tests against local containers"
	@echo "  make local-down     Stop and clean up local containers"
	@echo "  make dashboard-test Run typecheck, unit tests, and Vite build in apps/dashboard"
	@echo "  make dashboard-dev  Start Vite dev server for apps/dashboard"

check-prereqs:
	@git --version
	@docker --version
	@docker compose version
	@docker run --rm grafana/k6:latest version
	@go version
	@node --version
	@npm --version
	@terraform version | head -n 1

k6-version:
	docker run --rm grafana/k6:latest version

test-api:
	cd apps/demo-api && go test -v ./...

test-control:
	cd apps/control-api && go test -v ./...

tf-validate:
	terraform -chdir=infra/00-bootstrap fmt -check -recursive && terraform -chdir=infra/00-bootstrap init -backend=false -input=false && terraform -chdir=infra/00-bootstrap validate
	terraform -chdir=infra/01-foundation fmt -check -recursive && terraform -chdir=infra/01-foundation init -backend=false -input=false && terraform -chdir=infra/01-foundation validate
	terraform -chdir=infra/02-eks-arena fmt -check -recursive && terraform -chdir=infra/02-eks-arena init -backend=false -input=false && terraform -chdir=infra/02-eks-arena validate

local-up:
	GIT_COMMIT=$$(git rev-parse --short HEAD 2>/dev/null || echo dev-local) docker compose -f docker-compose.local.yml up --build -d

local-digests:
	@docker image inspect liveops-demo-api:v1.0.0-stable --format '{{index .RepoTags 0}} | ID={{.Id}} | Arch={{.Os}}/{{.Architecture}}'
	@docker image inspect liveops-demo-api:v1.1.0-candidate --format '{{index .RepoTags 0}} | ID={{.Id}} | Arch={{.Os}}/{{.Architecture}}'

local-smoke:
	docker run --rm -i -e "BASE_URL=$${SMOKE_STABLE_URL:-http://host.docker.internal:8081}" -e "OPERATOR_TEST_TOKEN=$${OPERATOR_TEST_TOKEN:-local-dev-operator-token}" grafana/k6:latest run - < tests/k6/smoke.js
	docker run --rm -i -e "BASE_URL=$${SMOKE_CANDIDATE_URL:-http://host.docker.internal:8082}" -e "OPERATOR_TEST_TOKEN=$${OPERATOR_TEST_TOKEN:-local-dev-operator-token}" grafana/k6:latest run - < tests/k6/smoke.js

local-down:
	docker compose -f docker-compose.local.yml down --remove-orphans

dashboard-test:
	cd apps/dashboard && npm run typecheck && npm test && npm run build

dashboard-dev:
	cd apps/dashboard && npm run dev

endif
