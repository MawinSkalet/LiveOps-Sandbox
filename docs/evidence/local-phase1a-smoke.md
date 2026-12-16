# Phase 1A Local Smoke Verification Record

- **Environment:** `Local` (Docker Desktop `29.1.3` on Windows; zero AWS resources provisioned)
- **UTC Timestamp:** `2026-12-16T13:05:07Z`
- **Git Commit (Build `GIT_COMMIT`):** `1bb0329` (uncommitted Phase 1A working tree)
- **AWS Runtime Status:** `Offline`

## 1. Go Unit Tests (`make test-api`)

Host `go` was not installed; unit tests executed inside `golang:1.24-alpine`:

```text
?   	github.com/MawinSkalet/LiveOps-Sandbox/apps/demo-api/cmd/demo-api	[no test files]
=== RUN   TestHealthReadinessVersionAndProduct
--- PASS: TestHealthReadinessVersionAndProduct (0.00s)
=== RUN   TestRequestIDValidationAndReuse
--- PASS: TestRequestIDValidationAndReuse (0.00s)
=== RUN   TestValidCheckoutTotals
--- PASS: TestValidCheckoutTotals (0.00s)
=== RUN   TestInvalidCheckoutInputsReturn400
--- PASS: TestInvalidCheckoutInputsReturn400 (0.00s)
=== RUN   TestRestrictedFaultTriggerMatrix
--- PASS: TestRestrictedFaultTriggerMatrix (0.00s)
=== RUN   TestCORSAndMethodHandling
--- PASS: TestCORSAndMethodHandling (0.00s)
PASS
ok  	github.com/MawinSkalet/LiveOps-Sandbox/apps/demo-api/internal/server	0.009s
```

## 2. Local Container Image Digests (`make local-digests`)

Built from [apps/demo-api/Dockerfile](../../apps/demo-api/Dockerfile) with `public.ecr.aws/awsguru/aws-lambda-adapter:1.1.0` and `gcr.io/distroless/static-debian12:nonroot`:

| Release Tag | Local Image ID (`sha256`) | Platform | `failure_capable` |
| --- | --- | --- | --- |
| `liveops-demo-api:v1.0.0-stable` | `sha256:c4983e8500fc8da190ed9188a26c42943d6352b5ec01ec409f958f4d48e42ed2` | `linux/amd64` | `false` |
| `liveops-demo-api:v1.1.0-candidate` | `sha256:9413350579de2807f01dbaf4631c44d6a9955d6343c094b450a6274f37dc1c6b` | `linux/amd64` | `true` |

> **Note:** Local `.Id` digests identify the built OCI images prior to ECR push in Phase 1D.

## 3. Containerized `k6` Smoke Results (`make local-smoke`)

Executed [tests/k6/smoke.js](../../tests/k6/smoke.js) inside `grafana/k6:latest` (`k6 v2.3.0`) against each container separately:

- **Stable (`http://host.docker.internal:8081`)**
  - HTTP Requests: `8`
  - Checks Passed: `19 / 19` (`Checks Failed: 0`)
  - Verified `/healthz` (`200`), `/readyz` (`200`), `/version` (`failure_capable: false`), `/product` (`LIVEOPS-PASS-01`, `490 THB`), valid `POST /checkout` (`200`), invalid `POST /checkout` (`400 INVALID_CHECKOUT_INPUT`), spoofed public `POST /checkout` (`200`), and authenticated operator probe `POST /test/checkout` with fault header (`200 approved`).

- **Candidate (`http://host.docker.internal:8082`)**
  - HTTP Requests: `8`
  - Checks Passed: `19 / 19` (`Checks Failed: 0`)
  - Verified `/healthz` (`200`), `/readyz` (`200`), `/version` (`failure_capable: true`), `/product` (`LIVEOPS-PASS-01`, `490 THB`), valid `POST /checkout` (`200`), invalid `POST /checkout` (`400 INVALID_CHECKOUT_INPUT`), spoofed public `POST /checkout` (`200`), and authenticated operator probe `POST /test/checkout` with fault header (`500 CHECKOUT_CANDIDATE_FAULT`).

## 4. Local Cleanup (`make local-down`)

- Stopped and removed `liveops-demo-api-stable`, `liveops-demo-api-candidate`, and network `liveopssandbox_default`.
- Confirmed `docker ps --filter "name=demo-api"` returned 0 running containers.
