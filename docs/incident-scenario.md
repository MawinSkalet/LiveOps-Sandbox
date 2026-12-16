# Incident Scenario, API Contract, and Evidence Schema

This specification defines the single stateless product, the HTTP contract for `apps/demo-api`, the exact conditions under which a controlled failure occurs, and how request and run-level evidence is captured and measured.

## 1. Product Domain and Stateless Checkout

Business logic is intentionally minimal so the release lifecycle, traffic split, failure isolation, and recovery metrics remain the focus.

| Field | Fixed Value | Notes |
| --- | --- | --- |
| `sku` | `LIVEOPS-PASS-01` | Single supported SKU |
| `name` | `LiveOps Flash Workshop Pass` | Hardcoded catalog item |
| `unit_price_thb` | `490` | Integer THB amount |
| `currency` | `THB` | Fixed currency |
| `max_quantity` | `5` | Allowed range `1..5` |

> **Sandbox Notice:** `POST /checkout` is a stateless simulation. No user data, payment card details, or order records are persisted or charged.

---

## 2. HTTP API Contract (`apps/demo-api`)

### Standard Response Headers (Every Response)

All responses from `apps/demo-api`—including `200 OK`, `400 Bad Request`, and `500 Internal Server Error`—MUST include these headers so callers, k6 checks, and the dashboard can verify exactly which release served each request:

| Header | Example Value | Purpose |
| --- | --- | --- |
| `X-Request-Id` | `req_01JFAKE9W2B...` | Unique correlation ID per HTTP request |
| `X-Release-Version` | `v1.0.0-stable` or `v1.1.0-candidate` | Human-readable application release identifier |
| `X-Git-Commit` | `a1b2c3d` | Short Git SHA embedded at build time |
| `X-Runtime-Env` | `local` / `aws-lambda` / `kind` / `eks` | Active runtime environment |
| `X-Executed-Version` | `v1.0.0-stable` or `$LATEST` / Lambda version number | Executed revision identifier (mapped to Lambda `$LATEST` or numeric published version on AWS) |

### Endpoints

#### `GET /healthz`
Liveness probe endpoint. Always returns `200 OK` while the HTTP server process is alive.
```json
{
  "status": "ok"
}
```

#### `GET /readyz`
Readiness probe endpoint. Returns `200 OK` when the process is ready to accept traffic.
```json
{
  "status": "ready",
  "release": "v1.0.0-stable",
  "commit": "a1b2c3d"
}
```

#### `GET /version`
Returns build metadata and whether this revision is fault-capable (`false` for `stable`, `true` for `candidate`).
```json
{
  "service": "demo-api",
  "release": "v1.0.0-stable",
  "commit": "a1b2c3d",
  "runtime": "local",
  "failure_capable": false
}
```

#### `GET /product`
Returns the single hardcoded product definition along with release metadata.
```json
{
  "sku": "LIVEOPS-PASS-01",
  "name": "LiveOps Flash Workshop Pass",
  "unit_price_thb": 490,
  "currency": "THB",
  "max_quantity": 5,
  "release": "v1.0.0-stable",
  "commit": "a1b2c3d"
}
```

#### `POST /checkout`
Stateless checkout endpoint.

**Request Body:**
```json
{
  "sku": "LIVEOPS-PASS-01",
  "quantity": 2
}
```

**Success Response (`200 OK`):**
```json
{
  "status": "approved",
  "order_id": "ord_01JFAKE9W2B...",
  "sku": "LIVEOPS-PASS-01",
  "quantity": 2,
  "total_thb": 980,
  "currency": "THB",
  "release": "v1.0.0-stable",
  "commit": "a1b2c3d",
  "executed_version": "v1.0.0-stable",
  "runtime": "local",
  "request_id": "req_01JFAKE9W2B...",
  "timestamp_utc": "2026-12-16T12:40:00.123Z",
  "duration_ms": 2.41
}
```

**Validation Failure Response (`400 Bad Request`):**
Returned if JSON is malformed, `sku != "LIVEOPS-PASS-01"`, or `quantity < 1` or `quantity > 5`.
```json
{
  "status": "invalid_request",
  "error_code": "INVALID_CHECKOUT_INPUT",
  "message": "quantity must be between 1 and 5 for sku LIVEOPS-PASS-01",
  "release": "v1.0.0-stable",
  "commit": "a1b2c3d",
  "request_id": "req_01JFAKE9W2B...",
  "duration_ms": 0.48
}
```

**Controlled Candidate Fault Response (`500 Internal Server Error`):**
Returned only when all restricted failure trigger rules in Section 3 match.
```json
{
  "status": "failed",
  "error_code": "CHECKOUT_CANDIDATE_FAULT",
  "message": "Controlled candidate checkout fault triggered by authorized operator test probe",
  "release": "v1.1.0-candidate",
  "commit": "e4f5g6h",
  "executed_version": "v1.1.0-candidate",
  "runtime": "aws-lambda",
  "request_id": "req_01JFAKE9W2B...",
  "timestamp_utc": "2026-12-16T12:41:05.890Z",
  "duration_ms": 1.12
}
```

---

## 3. Exact Restricted Failure Trigger Rule

During a canary rollout (`90% stable / 10% candidate`), **public visitor checkouts MUST stay healthy (`200 OK`)** even while the operator triggers the incident probe.

`POST /checkout` returns `HTTP 500` (`error_code: "CHECKOUT_CANDIDATE_FAULT"`) **if and only if ALL FOUR conditions hold simultaneously**:

1. **Candidate Revision Capability:** The serving instance is built/configured as the candidate release (`RELEASE_CHANNEL=candidate` and `FAULT_INJECTION_ENABLED=true`). The stable revision (`v1.0.0-stable`) always runs with `RELEASE_CHANNEL=stable` and `FAULT_INJECTION_ENABLED=false` and therefore never enters the fault path.
2. **Fault Trigger Header Present:** The HTTP request includes `X-LiveOps-Fault-Mode: checkout-500`.
3. **Valid Operator Test Authentication:**
   - **Local Docker / Kind (Phase 1A–2A):** Request header `X-LiveOps-Test-Token` equals the configured `OPERATOR_TEST_TOKEN` using constant-time comparison (`crypto/subtle.ConstantTimeCompare`). Requests without a matching token ignore `X-LiveOps-Fault-Mode` and process as normal checkouts.
   - **AWS Cloud Session (Phase 1C–1D):** The public API Gateway route `POST /checkout` explicitly strips or blocks `X-LiveOps-Fault-Mode` and `X-LiveOps-Test-Token` before forwarding to Lambda. Only the authenticated operator/k6 route (`POST /test/checkout`, protected by Cognito JWT + operator identity check or authorized ECS Fargate task credential) is allowed to pass the fault header and test token downstream to the Lambda `live` alias.
4. **Valid Request Payload:** The request JSON passes schema validation (`sku == "LIVEOPS-PASS-01"` and `1 <= quantity <= 5`). Invalid payloads always return `400 Bad Request` so input validation bugs are never masked as `500`.

### Why Header-Gated Activation on an Immutable Candidate?
Published AWS Lambda versions are immutable—their code and environment configuration cannot be edited in place once published. By deploying `v1.1.0-candidate` as an immutable image digest with `FAULT_INJECTION_ENABLED=true` and gating the fault on an authenticated operator header:
- The `live` alias can first serve healthy canary traffic (`90% stable / 10% candidate` with normal requests returning `200 OK` on both versions).
- When the operator enables the fault probe, only requests from the designated operator test route fail on `v1.1.0-candidate`, while public visitors continue receiving `200 OK` on both versions.
- No mid-demo image rebuild or Lambda version re-publication is required, keeping the demo deterministic and within the 60-minute AWS window.

---

## 4. Evidence Capture Schema

Every request executed by k6 smoke/load tests or dashboard probes is recorded in JSONL format, and every completed session produces a sanitized `summary.json` under `docs/evidence/<run-id>/summary.json`.

### Per-Request Record (JSONL)

```json
{
  "timestamp_utc": "2026-12-16T12:41:05.890Z",
  "request_id": "req_01JFAKE9W2B123456",
  "endpoint": "/test/checkout",
  "probe_mode": "operator_fault_probe",
  "release": "v1.1.0-candidate",
  "commit": "e4f5g6h",
  "executed_version": "4",
  "http_status": 500,
  "duration_ms": 48.20,
  "server_duration_ms": 1.12,
  "error_code": "CHECKOUT_CANDIDATE_FAULT",
  "runtime": "aws-lambda"
}
```

Allowed `probe_mode` values:
- `public`: unauthenticated public visitor checkout (`POST /checkout`, no fault headers).
- `operator_normal`: authenticated operator test request without fault header (`POST /test/checkout`, expects `200 OK`).
- `operator_fault_probe`: authenticated operator fault probe with `X-LiveOps-Fault-Mode: checkout-500` (expects `500` when routed to `candidate`, `200` when routed to `stable`).

### Run Summary Record (`docs/evidence/<run-id>/summary.json`)

```json
{
  "run_id": "20261216T1230Z-aws-lambda-01",
  "environment": "aws-lambda-ap-southeast-7",
  "utc_window": {
    "start_utc": "2026-12-16T12:30:00Z",
    "end_utc": "2026-12-16T13:18:00Z"
  },
  "commit": "a1b2c3d",
  "workflow_url": "https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/000000000",
  "images": {
    "stable_digest": "sha256:...",
    "candidate_digest": "sha256:..."
  },
  "configured_weights": [
    { "timestamp_utc": "2026-12-16T12:40:00Z", "stable_pct": 100, "candidate_pct": 0 },
    { "timestamp_utc": "2026-12-16T12:42:00Z", "stable_pct": 90, "candidate_pct": 10 },
    { "timestamp_utc": "2026-12-16T12:45:12Z", "stable_pct": 100, "candidate_pct": 0 }
  ],
  "observed_counts": {
    "stable": 1620,
    "candidate": 180
  },
  "http_5xx_count": 24,
  "http_5xx_rate": 0.0133,
  "p95_latency_ms": 64.5,
  "first_500_utc": "2026-12-16T12:44:31.210Z",
  "rollback_completed_utc": "2026-12-16T12:45:12.400Z",
  "first_post_rollback_200_utc": "2026-12-16T12:45:13.050Z",
  "followup_sample_size": 20,
  "followup_5xx_count": 0,
  "recovery_time_seconds": 41.84,
  "teardown_verified": true,
  "teardown_inventory_check_utc": "2026-12-16T13:17:00Z",
  "cost_before_credits_usd": "unavailable",
  "cash_charged_thb": 0
}
```

> **Note:** The JSON snippets above illustrate the required schema; exact values are populated only from verified test runs. Always keep `configured_weights` (intended alias percentage) strictly separate from `observed_counts` (actual invocations recorded per executed version).

### Redaction and Missing-Data Rules
- **Mandatory Redaction:** Before saving any evidence file under `docs/evidence/`, strip or mask AWS account IDs, Cognito user pool/client secrets, JWTs, `OPERATOR_TEST_TOKEN`, Discord webhooks, and personal IP addresses. Keep raw unredacted captures under `raw-evidence/` or `logs/` (both gitignored).
- **No Fabricated Numbers:** If a metric was not captured or AWS Cost Explorer billing data has not yet settled at session close, record its value explicitly as `"unavailable"` and update only after real billing data is observed.

---

## 5. State Sketch and Recovery Measurement Definition

### Lifecycle State Diagram

```mermaid
stateDiagram-v2
    [*] --> Offline
    Offline --> Normal_Stable_100 : Provision session (100% stable)
    Normal_Stable_100 --> Canary_Healthy_90_10 : Shift live alias to 90% stable / 10% candidate
    Canary_Healthy_90_10 --> Failing_Candidate_500 : Enable authenticated operator fault probe
    Failing_Candidate_500 --> Rolling_Back : Trigger operator rollback (even during cooldown)
    Rolling_Back --> Recovered_Stable_100 : Alias confirmed 100% stable + 20/20 follow-up probes 200 OK
    Recovered_Stable_100 --> Teardown_Verified : Destroy stack + verify zero remaining resources
    Teardown_Verified --> Offline : Mark AWS runtime Offline in portfolio
```

### State Matrix

| State | Alias Weight (`stable` / `candidate`) | Public `POST /checkout` | Operator Fault Probe | Observed Metrics | Transition / Exit Condition |
| --- | --- | --- | --- | --- | --- |
| `Offline` | N/A (No AWS stack) | Unavailable (or local Docker only) | N/A | Shows last recorded run with timestamp & commit | Manual protected workflow deploys Phase 1D session |
| `Normal_Stable_100` | `100%` / `0%` | `200 OK` (`v1.0.0-stable`) | `200 OK` (`v1.0.0-stable`) | `0` HTTP 5xx; baseline p95 captured | Stable smoke checks pass; anonymous operator call verified denied |
| `Canary_Healthy_90_10` | `90%` / `10%` | `200 OK` (split across both versions) | Not yet enabled (`operator_normal` -> `200 OK`) | Observed split roughly ~90/10 recorded separately from weight | Both stable and candidate invocations observed with `0` 5xx |
| `Failing_Candidate_500` | `90%` / `10%` | `200 OK` (healthy for visitors) | `500` when hitting `candidate`; `200` when hitting `stable` | Candidate HTTP 5xx rises; `first_500_utc` (`t0`) recorded | First verified `CHECKOUT_CANDIDATE_FAULT` from candidate recorded |
| `Rolling_Back` | Transitioning -> `100%` / `0%` | `200 OK` | Re-probing after alias confirmation | Alias update API call confirmed | Lambda `live` alias confirmed at `100% stable / 0% candidate` |
| `Recovered_Stable_100` | `100%` / `0%` | `200 OK` (`v1.0.0-stable`) | `200 OK` (`v1.0.0-stable`, fault header ignored) | `first_post_rollback_200_utc` (`t1`) + `20/20` follow-up probes `200 OK` | `recovery_time_seconds` computed and evidence exported |
| `Teardown_Verified` | Destroyed | Offline | Offline | `teardown_verified: true` after AWS inventory check | Zero leftover tasks, functions, APIs, tables, or IPs confirmed |

### Exact Recovery Measurement Rule

To prevent artificially optimistic recovery numbers during weighted canary routing, recovery time MUST be measured strictly as follows:

1. **Incident Start (`t0 = first_500_utc`):** Record the UTC timestamp of the first observed `HTTP 500` (`error_code == "CHECKOUT_CANDIDATE_FAULT"`, `release == "v1.1.0-candidate"`) returned to the operator fault probe while the `90% / 10%` split is active.
2. **Alias Rollback:** Trigger rollback via `control-api` (permitted even during k6 load-test cooldown) to set the Lambda `live` alias back to `100% stable / 0% candidate`. Record `rollback_completed_utc` only after the AWS API confirms the alias routing weights are updated.
3. **Recovery Completion (`t1 = first_post_rollback_200_utc`):** Replay the **exact same** operator fault probe (`POST /test/checkout` with `X-LiveOps-Fault-Mode: checkout-500`) **strictly after** `rollback_completed_utc`. Record `t1` as the timestamp of the first `200 OK` response served by `v1.0.0-stable`.
   - *Rule:* A `200 OK` observed while the `90% / 10%` split was still active (merely because that request happened to hit the 90% stable bucket) MUST NEVER be counted as recovery.
4. **Follow-Up Verification Sample:** Immediately run `N = 20` consecutive replays of the same operator fault probe against the `live` alias. Recovery is marked verified only when all `20/20` requests return `HTTP 200` from `v1.0.0-stable` with `0` responses from `v1.1.0-candidate` and `0` HTTP 5xx errors.
5. **Computed Interval:**
   ```text
   recovery_time_seconds = first_post_rollback_200_utc - first_500_utc
   ```

---

## 6. Read-Only CI/CD Gate & GitOps Drift Evidence Schemas

To expose DevSecOps pipeline gates and Kubernetes GitOps reconciliation honestly without giving the public frontend any trigger privileges or private cluster access, the dashboard consumes two sanitized read-only JSON snapshots.

### `ci-status.json` (Sanitized CI/CD Gate Summary)

Published by GitHub Actions (without secrets or AWS credentials) and displayed in the Read-Only CI/CD & DevSecOps Gate Panel—including when a failing gate blocks release so `v1.0.0-stable` remains protected:

```json
{
  "run_id": 1234567890,
  "commit": "f9e8d7c",
  "branch": "pr-14-fault-test",
  "conclusion": "failure",
  "release_blocked": true,
  "workflow_url": "https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/1234567890",
  "updated_utc": "2026-12-16T12:25:00Z",
  "gates": [
    { "name": "Go Test", "status": "pass" },
    { "name": "Gitleaks", "status": "fail" },
    { "name": "Docker Build", "status": "skipped" },
    { "name": "Trivy Scan", "status": "skipped" },
    { "name": "Terraform Validate", "status": "pass" }
  ]
}
```

Allowed `gates[].status` values: `"pass"`, `"fail"`, `"skipped"`.

### `gitops-status.json` (GitOps Desired vs. Live & Drift Self-Heal)

Captured during Phase 2A (`kind`) or Phase 2B (optional EKS) and rendered in the `K8s Arena` panel. Defaults to `cluster_mode: "sleeping"` when no cluster is running:

```json
{
  "cluster_mode": "kind-local",
  "desired": {
    "git_commit": "a1b2c3d",
    "path": "gitops/apps/demo-api",
    "image_digest": "sha256:9f2c...",
    "replicas": 2
  },
  "live": {
    "sync_status": "Synced",
    "health_status": "Healthy",
    "image_digest": "sha256:9f2c...",
    "replicas": 2,
    "drift_detected": false
  },
  "last_sync_utc": "2026-12-16T14:10:00Z",
  "self_heal_events": [
    {
      "detected_utc": "2026-12-16T14:08:12Z",
      "resolved_utc": "2026-12-16T14:08:19Z",
      "reason": "Manual kubectl replica drift (2 -> 1) reverted by Argo CD self-heal"
    }
  ]
}
```

Allowed `cluster_mode` values: `"sleeping"`, `"kind-local"`, `"eks-ap-southeast-7"`. Allowed `live.sync_status` values: `"Synced"`, `"OutOfSync"`, `"Unknown"`.
