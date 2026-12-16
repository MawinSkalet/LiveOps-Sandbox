# Two-Minute Interview Demo Script & Verified Resume Bullets

This walkthrough is designed to be presented **offline** (using GitHub Pages, GitHub Actions runs, and sanitized evidence files in Git) with **zero live AWS compute running**.

---

## 1. Two-Minute Interview Walkthrough (`0:00` – `2:00`)

| Time | What to Show on Screen | Key Talking Points |
| --- | --- | --- |
| **0:00 – 0:20** | Open the [LiveOps Sandbox Portfolio Dashboard](https://mawinskalet.github.io/LiveOps-Sandbox/) (`Offline / Recorded` mode) and [CI Run #49871311677](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49871311677). | *"Everything starts with zero always-on cloud resources. On every push, GitHub Actions runs Go tests, Vitest + Vite build, Gitleaks secret scanning, Terraform validate, and Trivy IaC/container scans—all 6 gates pass before AWS is ever touched."* |
| **0:20 – 0:45** | Show [Deploy Run #49863258443](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49863258443) and [`summary.json`](evidence/20261216T1752Z-aws-lambda-01/summary.json) (`images`, `security_checks`). | *"AWS sessions run only manually behind GitHub OIDC and environment approval in Sydney `ap-southeast-2`. Two immutable container digests (`v4` stable and `v5` candidate) were built once with AWS Lambda Web Adapter. Public `/checkout` strips fault headers (`200 OK`), while anonymous `/test/checkout` is blocked (`401`) by Cognito JWT + TOTP MFA."* |
| **0:45 – 1:15** | Show the Canary Split card on the dashboard and [`k6-canary-summary.txt`](evidence/20261216T1752Z-aws-lambda-01/k6-canary-summary.txt). | *"I shifted the Lambda `live` alias to 90% `v4` / 10% `v5` and ran bounded k6 load (`15 RPS` for `30s`, `0` retries). Across `446` requests, real traffic split `400` (`89.7%`) to `v4` and `46` (`10.3%`) to `v5`, `1,784/1,784` checks passing at `p95=268.47 ms`."* |
| **1:15 – 1:45** | Open [`2026-12-16-canary-checkout-500.md`](postmortems/2026-12-16-canary-checkout-500.md) (`incident_and_recovery`). | *"Next, an authenticated operator fault probe hit `v5` and triggered a controlled `HTTP 500` (`17:54:25.172Z`). Rolling the Lambda alias pointer back to `100% v4` restored `HTTP 200` on the very first probe at `17:54:28.166Z`—a measured **`2.993s`** recovery interval verified across `10/10` follow-up checks."* |
| **1:45 – 2:00** | Show [`teardown-inventory-check.txt`](evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt) and [`finops-report.md`](finops-report.md). | *"Finally, an independent OIDC teardown role ran `terraform destroy` and verified `0` active session resources across 9 AWS service categories while staying at **THB 0 out-of-pocket** on AWS Free Plan credits."* |

*(Optional interactive follow-up if the interviewer asks to see live containers locally: run `make local-up` + `make dashboard-dev`, switch the dashboard to **Local Live**, send `POST /checkout`, trigger fault probe `500` against `:8082`, and stop cleanly with `make local-down`.)*

---

## 2. Verified Resume Bullets (Phase 1D Proven)

> **LiveOps Sandbox** — *Go, Docker, Terraform, AWS (Lambda, API Gateway, ECR, Cognito), GitHub Actions OIDC, React/TypeScript, k6*
> - Built an immutable container release pipeline with Terraform, GitHub Actions OIDC, Gitleaks, Trivy, and Infracost support, deploying two digest-pinned versions of a stateless Go API onto AWS Lambda (`ap-southeast-2`) via AWS Lambda Web Adapter behind Cognito TOTP MFA and API Gateway HTTP API.
> - Executed a weighted **90/10** Lambda canary release (`446` bounded k6 requests: `400` stable / `46` candidate, `p95=268.47 ms`), triggered a controlled `HTTP 500` defect on the candidate version, and restored `100%` healthy traffic via alias rollback in **`2.993` seconds** (`10/10` post-rollback probes passing).
> - Engineered a **THB 0** ephemeral FinOps architecture featuring header-stripping security boundaries, DynamoDB load locks, automated `terraform destroy` workflows, and a 9-category AWS inventory check verifying **`0` leftover active resources** after teardown.

*(Note: Phase 2 Kubernetes / Argo CD / Prometheus / Grafana enhancements are scoped separately and intentionally omitted from verified AWS resume bullets until executed.)*
