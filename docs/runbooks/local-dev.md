# Local Development Runbook

This runbook documents workstation prerequisites, containerized `k6`, environment setup, and the standard local `start`, `smoke test`, and `stop` commands for **LiveOps Sandbox**.

## 1. Workstation Prerequisites

| Tool | Required Phase | Purpose | Windows Install Reference |
| --- | --- | --- | --- |
| `git` | Phase 0+ | Version control and repository hygiene | `winget install --id Git.Git --exact` |
| `docker` + `docker compose` | Phase 0+ | Build/run `demo-api`, `k6`, and local stacks | Docker Desktop for Windows |
| `grafana/k6:latest` (container) | Phase 0+ | Reproducible local smoke and load testing | `docker pull grafana/k6:latest` |
| `go` | Phase 1A+ | Build and unit test `apps/demo-api` and `apps/control-api` | `winget install --id GoLang.Go --exact` (Administrator terminal) or https://go.dev/dl/ |
| `node` + `npm` | Phase 1B+ | Build and run `apps/dashboard` (React + Vite + TypeScript) | `winget install --id OpenJS.NodeJS.LTS --exact` |
| `terraform` | Phase 1C+ | Validate, plan, and apply isolated IaC roots | https://developer.hashicorp.com/terraform/install |
| `make` (optional convenience) | Phase 0+ | Short aliases for local scripts | `winget install --id GnuWin32.Make` or `ezwinports.make` |
| `aws` CLI | Deferred (Phase 1D) | Check Free plan/credits and verify AWS teardown | Install before Phase 1D session |
| `kubectl`, `kind`, `helm` | Deferred (Phase 2A) | Local Kubernetes rehearsal and GitOps sync | Install before Phase 2A |

## 2. Verify Prerequisites

Run the automated check script from the repository root:

```powershell
# Using Make
make check-prereqs

# Or directly with PowerShell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-prereqs.ps1
```

If `go` reports `MISSING`, open an **Administrator** PowerShell window and run:

```powershell
winget install --id GoLang.Go --exact
```

Reopen your terminal afterward and re-run `make check-prereqs`.

## 3. Containerized k6 Verification

We run `k6` inside Docker (`grafana/k6:latest`) so load tests execute identically across Windows, Linux, and CI/Fargate without installing a host binary.

```powershell
# Pull image if not already present locally
docker pull grafana/k6:latest

# Verify k6 runs inside Docker
make k6-version
# Equivalent direct command:
docker run --rm grafana/k6:latest version
```

## 4. Local Environment Setup

Copy the tracked template into an untracked `.env` file before running local containers:

```powershell
# PowerShell
Copy-Item .env.example .env
```

```bash
# POSIX / Git Bash
cp .env.example .env
```

> **Security Reminder:** Never place AWS access keys, Cognito client secrets, or Discord webhooks into `.env` or `.env.example`. Only local placeholder tokens (such as `OPERATOR_TEST_TOKEN=local-dev-operator-token`) belong in `.env`.

## 5. Local Lifecycle Commands (`test`, `start`, `digests`, `smoke test`, `stop`)

### Run Go Unit Tests (`apps/demo-api`)

Uses host `go` if installed, or automatically falls back to `golang:1.27.5-alpine` inside Docker:

```powershell
make test-api
# Direct PowerShell:
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-dev.ps1 -Action test-api
```

### Start Local Stack (`v1.0.0-stable` on `:8081`, `v1.1.0-candidate` on `:8082`)

```powershell
make local-up
# Direct PowerShell:
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-dev.ps1 -Action up
# Underlying Docker Compose command:
docker compose -f docker-compose.local.yml up --build -d
```

### Inspect Built Image Digests

```powershell
make local-digests
# Direct PowerShell:
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-dev.ps1 -Action digests
```

### Run Local k6 Smoke Test

```powershell
make local-smoke
# Direct PowerShell:
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-dev.ps1 -Action smoke
# Underlying containerized k6 commands (stdin-piped so non-ASCII host paths work on Windows):
Get-Content -Raw tests/k6/smoke.js | docker run --rm -i -e BASE_URL=http://host.docker.internal:8081 -e OPERATOR_TEST_TOKEN=local-dev-operator-token grafana/k6:latest run -
Get-Content -Raw tests/k6/smoke.js | docker run --rm -i -e BASE_URL=http://host.docker.internal:8082 -e OPERATOR_TEST_TOKEN=local-dev-operator-token grafana/k6:latest run -
```

### Stop and Clean Up Local Stack

```powershell
make local-down
# Direct PowerShell:
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/local-dev.ps1 -Action down
# Underlying Docker Compose command:
docker compose -f docker-compose.local.yml down --remove-orphans
```

### Run Dashboard (`apps/dashboard`)

Install frontend dependencies once, then verify typecheck/tests/build or start the Vite dev server alongside `make local-up`:

```powershell
# First-time install
cd apps/dashboard; npm install; cd ../..

# Typecheck, Vitest unit/component tests, and production Vite build
make dashboard-test

# Start local Vite dev server (defaults to http://localhost:5173)
make dashboard-dev
```

When testing **Local Live** mode in the dashboard, make sure `make local-up` is running (`:8081` stable, `:8082` candidate, `:8083` `control-api`), enter `local-dev-operator-token` for fault probes, and enter `local-dev-control-token` for `control-api` traffic/load-test mutations unless overridden in `.env`.

### Phase 1C Control Plane, Terraform Validation & Offline Rehearsal

```powershell
# Run Go unit tests for apps/control-api
make test-control

# Check Terraform formatting, backend-free init, and validate both 00-bootstrap and 01-foundation
make tf-validate

# Rehearse unauthorized 401, bounded start 202, duplicate lock 409, rollback 200, stop 200, and cooldown 429
make local-up
make local-rehearsal
make local-down
```

See [the AWS Session & Recovery Runbook](aws-session-and-recovery.md) for deployment order and interrupted-workflow recovery steps.

## 6. Windows-Specific Notes

- **Container-to-host networking:** Inside the `grafana/k6:latest` container, reach services bound to Windows localhost ports via `http://host.docker.internal:8081` and `http://host.docker.internal:8082` (not `localhost`).
- **PowerShell 5.1 execution policy:** Always invoke repo scripts with `-ExecutionPolicy Bypass` (handled automatically by `Makefile`) if local script signing is restricted.
- **Line endings:** `.gitattributes` enforces `LF` for Go, shell, Terraform, YAML, and Markdown files (which avoids Docker Linux build errors) while preserving `CRLF` for `.ps1`, `.bat`, and `.cmd` scripts.
