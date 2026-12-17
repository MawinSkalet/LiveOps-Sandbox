# LiveOps Sandbox Architecture

This document defines the system architecture, security boundaries, and repository structure for **LiveOps Sandbox**, an AWS Cloud, DevOps, and SRE portfolio project targeting AWS Asia Pacific (Sydney) `ap-southeast-2`.

For cost governance, AWS Free Plan verification, and credit accounting, see [the FinOps report](finops-report.md). For the verified Phase 1D canary failure and rollback analysis, see [the incident postmortem](postmortems/2026-12-16-canary-checkout-500.md).

## 1. Architecture Principles

- **Build Once, Deploy Anywhere:** `apps/demo-api` is packaged as a single-architecture Linux container image with [AWS Lambda Web Adapter](https://github.com/aws/aws-lambda-web-adapter). The exact same immutable image digest runs locally in Docker, on AWS Lambda during Phase 1D, in local `kind` during Phase 2A, and optionally on Amazon EKS during Phase 2B.
- **THB 0 Out-of-Pocket & Zero Always-On AWS Resources:** Everyday development, CI security checks, Kubernetes rehearsals, and the public portfolio page run without live cloud infrastructure. AWS resources are provisioned only for short, planned verification sessions and destroyed immediately afterward.
- **Primary Region (`ap-southeast-2`):** All temporary AWS sessions target `ap-southeast-2` (Sydney). Pre-flight checks verified an active Free Plan (`FREE` / `ACTIVE`, `$140.0 USD` pre-session; reconciled `2026-12-17T10:30Z` at `$139.983695 USD` remaining, `$0.016305 USD` pre-credit usage, Cost Explorer `$0 USD`, `THB 0` cash, expiring `2027-06-16`) where Organization SCP `p-xom5e7tv` / `p-rskx9vb4` restricts regional services to `ap-southeast-2` (`ap-southeast-7` is `not-opted-in`), with verified quotas: Lambda concurrency `10`, Fargate On-Demand vCPU `30`, VPCs `5`. Phase 1D session [`20261216T1752Z-aws-lambda-01`](evidence/20261216T1752Z-aws-lambda-01/summary.json) completed deploy, 90/10 canary, rollback (`2.993s`), and verified teardown (`0` active resources remaining). Phase 2A ([`20261217T1015Z-kind-local`](evidence/20261217T1015Z-kind-local/summary.json)) verified Helm, Argo CD GitOps, HPA, pod self-heal, and Prometheus/Grafana locally on `kind` (`THB 0` AWS spend), while optional Phase 2B EKS was intentionally skipped (`infra/02-eks-arena/` offline-validated only, `0` clusters created).
- **Real Telemetry Only:** Every recorded request count, error rate, p95 latency, image digest, and recovery measurement comes from real execution and is labeled with its runtime environment, UTC timestamp, and Git commit. The frontend never simulates cloud deployments or displays prerecorded metrics as live AWS infrastructure.

## 2. System Architecture Diagram

```mermaid
flowchart TB
    subgraph REST["Resting and Always-Free Layer (GitHub)"]
        GHRepo["GitHub Public Repository (Code, IaC, Sanitized Evidence)"]
        GHActions["GitHub Actions CI (Tests, Gitleaks, Trivy, TF Validate, Infracost)"]
        GHPages["GitHub Pages (Static Portfolio, Offline View, Read-Only CI Status)"]
        GHRepo --> GHActions
        GHRepo --> GHPages
        GHActions -->|"Sanitized ci-status.json (Read-Only)"| GHPages
    end

    subgraph PHASE1["Phase 1 - Ephemeral Serverless Session (AWS ap-southeast-2)"]
        LocalDash["Local Operator Dashboard (React, Vite, TypeScript)"]
        Cognito["Amazon Cognito (MFA and JWT Operator Auth)"]
        ControlAPI["Control API (apps/control-api)"]
        DynamoLock["Amazon DynamoDB (Atomic Cooldown and Daily Cap Lock)"]
        FargateK6["ECS Fargate Task (Bounded k6 Load Generator)"]

        Visitor["Public Visitor Request"]
        APIGW["Amazon API Gateway HTTP API"]
        LambdaAlias["AWS Lambda 'live' Weighted Alias"]
        StableVer["Lambda Stable Version (v1.0.0-stable, 100% -> 90% -> 100%)"]
        CandidateVer["Lambda Candidate Version (v1.1.0-candidate, 0% -> 10% -> 0%)"]
        ECR["Amazon ECR (Immutable Image Digests)"]
        CW["Amazon CloudWatch (Logs and Metrics)"]

        LocalDash -->|"Sign In"| Cognito
        LocalDash -->|"Authenticated Operator Actions"| ControlAPI
        ControlAPI -->|"Verify JWT and Identity"| Cognito
        ControlAPI -->|"Acquire / Check Lock"| DynamoLock
        ControlAPI -->|"Shift Alias Weights and Rollback"| LambdaAlias
        ControlAPI -->|"Start / Stop Bounded Test"| FargateK6

        Visitor -->|"Public Checkout (Fault Headers Stripped)"| APIGW
        FargateK6 -->|"Authenticated Operator Test Traffic"| APIGW
        APIGW --> LambdaAlias
        LambdaAlias --> StableVer
        LambdaAlias --> CandidateVer
        ECR -.->|"Image Digest Pull"| StableVer
        ECR -.->|"Image Digest Pull"| CandidateVer
        StableVer --> CW
        CandidateVer --> CW
    end

    subgraph PHASE2["Phase 2 - Temporary Kubernetes Arena (Local kind First, Optional EKS)"]
        KindOrEKS["Local kind Cluster (Phase 2A) or Optional EKS Managed Node Group (Phase 2B)"]
        ArgoCD["Argo CD + Helm (GitOps Digest Sync and Drift Self-Heal)"]
        K8sPods["Demo API Pods + HPA + Metrics Server"]
        Obs["Prometheus + Grafana (Read-Only / Private) + Alloy / Loki / Alertmanager"]

        GHRepo -->|"Pinned Image Digest and Manifests"| ArgoCD
        ECR -.->|"Same Immutable Digest"| K8sPods
        ArgoCD --> K8sPods
        KindOrEKS --> ArgoCD
        KindOrEKS --> K8sPods
        KindOrEKS --> Obs
    end

    GHActions -.->|"Session Deploy Only via OIDC"| ECR
    GHActions -.->|"Protected Manual Workflow"| PHASE1
    GHActions -.->|"Optional Protected Workflow"| PHASE2
```

## 3. Security and Isolation Boundaries

### Public vs. Operator Separation
- **Public surface (`POST /checkout`, `GET /product`, `GET /version`, `GET /healthz`, `GET /readyz`):** Public visitors can inspect product metadata and submit stateless checkouts. On AWS, API Gateway strips or rejects operator fault headers on the public checkout path so external visitors cannot trigger HTTP 500 responses, start load tests, shift traffic weights, or invoke CI/CD.
- **Operator surface (`POST /test/checkout` and `apps/control-api`):** Changing Lambda alias weights, triggering rollback, and starting or stopping the ECS Fargate k6 task require Amazon Cognito authentication (MFA + JWT validation) plus an explicit operator identity check.
- **Abuse & cost guardrails:** The k6 Fargate runner enforces a fixed ceiling (`20 RPS` for `90s`, max `10` VUs, no retries, `180s` watchdog stop) alongside an atomic DynamoDB lock (`1` active job, `5-minute` cooldown, `10` runs/day). Rollback remains available even while cooldown is active.

### CI/CD Credentials and Terraform State Isolation
- **GitHub Actions OIDC:** Pull requests and routine pushes run unit tests, Gitleaks, Docker build, Trivy image/IaC scans, Terraform validation, and Infracost without AWS credentials or deployment permissions. AWS sessions authenticate only from protected manual workflows using short-lived OIDC tokens.
- **Read-Only CI Visibility:** The dashboard consumes only sanitized one-way metadata (`ci-status.json` or public GitHub Actions run status) and never triggers workflows or modifies repository state.
- **Separate Terraform roots with native S3 locking:**
  - `infra/00-bootstrap`: GitHub OIDC provider/roles and encrypted, versioned S3 state bucket. Retired last via independent operator credentials.
  - `infra/01-foundation`: Ephemeral serverless session resources (ECR, Lambda versions/alias, API Gateway, CloudWatch, Cognito, DynamoDB lock, ECS Fargate task). Destroyed at the end of every Phase 1D session.
  - `infra/02-eks-arena`: Optional temporary EKS cluster, VPC/subnets, managed node group, Argo CD, and observability stack. Destroyed first before touching `01-foundation`.
- **No secrets or state in Git:** `.gitignore` excludes `.env`, `*.tfvars`, `*.tfstate*`, `*.tfplan`, `*.pem`, `*.key`, and raw logs. Discord webhooks and sensitive tokens live outside Git and Terraform state (e.g., SSM Parameter Store `SecureString`).

## 4. Repository Map

| Path | Owner Phase | Purpose |
| --- | --- | --- |
| `apps/demo-api` | Phase 1A | Minimal stateless Go HTTP API packaged with Docker + AWS Lambda Web Adapter (`stable` and `candidate` releases). |
| `apps/dashboard` | Phase 1B | React + Vite + TypeScript dashboard showing checkout results, served version, metrics, timeline, and honest offline/recorded states. |
| `apps/control-api` | Phase 1C | Operator control plane handling Cognito verification, Lambda alias traffic shifting/rollback, and bounded k6 Fargate triggers. |
| `apps/arena-controller` | Phase 2A (deferred / optional) | Namespace-scoped Kubernetes helper stub (deferred; Phase 2A used Helm, Argo CD, k6, and Prometheus/Grafana directly). |
| `tests/k6` | Phase 1A–2A | k6 smoke, bounded Phase 1D AWS canary, and Phase 2A local `kind` HPA burst scripts. |
| `infra/00-bootstrap` | Phase 1C | Terraform root for GitHub OIDC roles and encrypted S3 Terraform state backend. |
| `infra/01-foundation` | Phase 1C | Terraform root for ephemeral Phase 1 serverless session infrastructure in `ap-southeast-2`. |
| `infra/02-eks-arena` | Phase 2A (EKS skipped) | Separate Terraform root for optional temporary EKS cluster and teardown workflow (offline-validated only; Phase 2B skipped). |
| `gitops` | Phase 2A | Helm charts and Argo CD manifests pinning the verified `demo-api` digest for `kind` and optional EKS. |
| `.github/workflows` | Phase 1B–1C | CI quality/security gates on PRs plus protected manual AWS deploy and teardown workflows. |
| `docs/evidence` | Phase 1D–3 | Sanitized session run summaries (`summary.json`), k6 outputs, screenshots, and teardown verification records. |
| `docs/postmortems` | Phase 1E | Incident postmortem reports documenting the controlled canary failure and measured rollback recovery. |
| `docs/runbooks` | Phase 0–3 | Operational procedures for local setup, AWS session execution, emergency rollback, and cleanup verification. |
| `scripts` | Phase 0–3 | Local prerequisite verification, local stack orchestration, and evidence redaction helpers. |
