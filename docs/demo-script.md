# Two-Minute Interview Demo Script, Resume Bullets & Q&A Prep

This walkthrough is designed to be presented **offline** (using GitHub Pages, GitHub Actions runs, and sanitized evidence files in Git) with **zero live AWS compute running**.

---

## 1. Primary Two-Minute Interview Walkthrough (`0:00` – `2:00` — Live AWS Session)

| Time | What to Show on Screen | Key Talking Points |
| --- | --- | --- |
| **0:00 – 0:20** | Open the [LiveOps Sandbox Portfolio Dashboard](https://mawinskalet.github.io/LiveOps-Sandbox/) (`Offline / Recorded` mode) and [CI Run #50031373110](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/50031373110). | *"Everything rests at zero always-on cloud compute. On every push, GitHub Actions runs Go tests, Vitest + Vite build, Gitleaks secret scanning (`17` commits, `0` leaks), Terraform validate across 3 roots, and Trivy IaC/container scans—all 6 gates pass before AWS is touched."* |
| **0:20 – 0:45** | Show [Deploy Run #49863258443](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49863258443) and [`summary.json`](evidence/20261216T1752Z-aws-lambda-01/summary.json) (`images`, `security_checks`). | *"AWS sessions run manually behind GitHub Actions OIDC and required reviewer approval in Sydney `ap-southeast-2`. Two immutable container digests (`v4` stable and `v5` candidate) were built once with AWS Lambda Web Adapter. Public `POST /checkout` strips fault headers (`HTTP 200`), while anonymous `POST /test/checkout` is rejected (`HTTP 401`) by Cognito JWT + TOTP MFA."* |
| **0:45 – 1:15** | Show the Canary Split chart on the dashboard and [`k6-canary-summary.txt`](evidence/20261216T1752Z-aws-lambda-01/k6-canary-summary.txt). | *"I shifted the Lambda `live` alias to 90% `v4` / 10% `v5` and ran bounded k6 load (`15 RPS` for `30s`, `0` retries). Across `446` requests, traffic split `400` (`89.7%`) to `v4` and `46` (`10.3%`) to `v5`, with `1,784/1,784` checks passing at `p95=268.47 ms`."* |
| **1:15 – 1:45** | Open [`2026-12-16-canary-checkout-500.md`](postmortems/2026-12-16-canary-checkout-500.md) (`incident_and_recovery`). | *"Next, an authenticated operator fault probe hit `v5` and triggered a controlled `HTTP 500` (`17:54:25.172Z`). Rolling the Lambda `live` alias pointer back to `100% v4` restored `HTTP 200` on the very first post-rollback probe (`17:54:28.166Z`)—a measured **`2.993s`** recovery verified by `10/10` follow-up checks."* |
| **1:45 – 2:00** | Show [`teardown-inventory-check.txt`](evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt) and [`finops-report.md`](finops-report.md). | *"An independent OIDC teardown role ran `terraform destroy` and audited 9 AWS service categories to verify `0` active resources remain. Total Free Plan credit delta reconciled to just **`$0.016305 USD`** (`$139.983695 USD` remaining), Cost Explorer `$0 USD`, and **THB 0 out-of-pocket**."* |

*(Optional live-container add-on if requested during technical screening: run `make local-up` + `make dashboard-dev`, switch the dashboard to **Local Live**, send `POST /checkout`, trigger fault probe `500` against `:8082`, and clean up with `make local-down`.)*

---

## 2. Separate 45-Second Local Kubernetes & GitOps Clip (`kind` — Zero AWS Spend)

Keep this clip strictly separate from the 2-minute AWS serverless walkthrough and label the runtime explicitly as **local Kubernetes (`kind`)**:

| Time | What to Show | Key Talking Points |
| --- | --- | --- |
| **0:00 – 0:15** | Open the dashboard GitOps panel and [`summary.json`](evidence/20261217T1015Z-kind-local/summary.json) (`gitops`, `pod_recovery`). | *"To practice GitOps and autoscaling without burning EKS credits, I rehearsed the same `demo-api` container on local `kind`. Argo CD synced the [Helm chart](../gitops/apps/demo-api/Chart.yaml) directly from GitHub `main` (`Synced / Healthy`), and deleting a live pod recovered `/checkout -> 200` via ReplicaSet in **`9.411s`**."* |
| **0:15 – 0:30** | Open [`k8s-hpa-and-pod-recovery.txt`](evidence/20261217T1015Z-kind-local/k8s-hpa-and-pod-recovery.txt). | *"A bounded `200 RPS`, `55s` k6 burst (`10,992` requests, `0` errors, `p95=2.6 ms`) pushed pod CPU to **`190%`** vs. the `50%` HPA target, scaling replicas **`2 -> 4`** while Argo CD stayed `Synced` thanks to `ignoreDifferences: [/spec/replicas]`."* |
| **0:30 – 0:45** | Open [`gitops-drift-proof.txt`](evidence/20261217T1015Z-kind-local/gitops-drift-proof.txt) and [`eks.tf`](../infra/02-eks-arena/eks.tf). | *"Patching CPU limits out-of-band (`150m -> 250m`) triggered Argo CD `selfHeal=true` to revert back to `150m` in **`2.757s`**. Prometheus (`8` up targets) and Grafana verified healthy, `kind delete cluster` left `0` clusters, and `infra/02-eks-arena` stayed offline-validated at **THB 0 AWS spend**."* |

---

## 3. Verified Resume Bullets (Copy-Paste Ready)

> **Important Honesty Boundary:** **AWS EKS is intentionally excluded** from the resume bullets below because only local Kubernetes (`kind`) was executed (`Phase 2B` EKS was skipped to preserve Free Plan credits). Only list cloud services and metrics backed by recorded evidence.

### Project Header
> **LiveOps Sandbox — Cloud, DevSecOps & SRE Release Simulator** | *Go, Docker, AWS (Lambda, API Gateway, ECR, Cognito, DynamoDB), Terraform, GitHub Actions OIDC, Kubernetes (`kind`), Helm, Argo CD, Prometheus/Grafana, k6, React/TypeScript*

### Option A — 3 Concise Bullets (Standard 1-Page Internship Resume)
- Engineered a **THB 0 out-of-pocket** AWS release pipeline using **Terraform** (modular `00-bootstrap` / `01-foundation` roots), **GitHub Actions OIDC** (zero static keys), **Gitleaks**, and **Trivy**, deploying immutable **AWS Lambda Web Adapter** Go container digests (`v4`, `v5`) behind **API Gateway HTTP API** and **Cognito TOTP MFA** in `ap-southeast-2`.
- Executed a weighted **90/10** Lambda canary release with bounded **k6** traffic (`446` requests: `400` stable / `46` candidate, `p95=268.47 ms`, `1,784/1,784` checks), triggered a controlled `HTTP 500` defect on `v5`, and restored healthy `100%` stable routing via alias rollback in **`2.993` seconds** (`10/10` follow-up checks), followed by `terraform destroy` and a 9-category audit verifying **`0` leftover resources** (`$0.016305 USD` Free Plan credit delta).
- Rehearsed Kubernetes GitOps and autoscaling locally on **`kind`** with **Helm**, **Argo CD**, **Metrics Server**, **Prometheus**, and **Grafana**, verifying **`9.411s`** ReplicaSet pod recovery, **`2 -> 4`** HPA scaling across `10,992` k6 requests (`190%` peak CPU, `0` failed requests), and **`2.757s`** automatic Argo CD drift self-heal without incurring AWS compute charges.

### Option B — 4 Targeted Bullets (If Highlighting Security / SRE Depth)
- Built a minimal distroless Go microservice (`v1.0.0-stable` & `v1.1.0-candidate`) with strict header-gated fault injection and `WORKDIR /var/task` (`0755`) permissions so identical immutable container images run locally in Docker, in **`kind`**, and on **AWS Lambda**.
- Enforced security and cost guardrails via API Gateway header stripping (`POST /checkout`), **Cognito MFA JWT** authorization (`POST /test/checkout`), atomic **DynamoDB** cooldown locks (keeping rollback unlocked during cooldown), and 6 **GitHub Actions** CI/DevSecOps gates (`Go Test`, `Vitest`, `Gitleaks`, `Terraform Validate`, `Trivy IaC & Image`).
- Measured weighted **90/10** Lambda canary behavior (`446` requests, `400`/`46` split) and **`2.993s`** alias rollback recovery from an injected `HTTP 500`, then verified complete stack destruction across 9 AWS resource categories (`0` active resources, reconciled `$139.983695 USD` remaining credits, **THB 0 cash**).
- Implemented **GitOps (`Argo CD` + `Helm`)**, **HPA (`2 -> 4` @ `50%` CPU)**, and **Prometheus/Grafana** observability on disposable local **`kind`** (`20261217T1015Z-kind-local`), documenting `9.411s` pod self-healing and `2.757s` drift remediation while publishing an offline **React + TypeScript** showcase on GitHub Pages.

---

## 4. Technical Interview Q&A Prep

### Q1: Why did your Go container crash with `Runtime.InvalidEntrypoint` (`13.4ms`) on AWS Lambda when it worked locally in Docker, and how did you fix it?
- **Root Cause:** `gcr.io/distroless/static-debian12:nonroot` defaults to `WORKDIR /home/nonroot` with mode `0700` owned by UID `65532`. Locally Docker ran as UID `65532`, so it worked, whereas the AWS Lambda sandbox launches container runtimes under an internal UID (`sbx_user`) that lacks `chdir` permission into `0700` `/home/nonroot`.
- **Fix:** Explicit `WORKDIR /var/task`, `--chmod=0755` on `/opt/extensions/lambda-adapter` and `/var/task/demo-api`, `CMD ["/var/task/demo-api"]`, and verifying with `docker run --user 12345:12345` locally before pushing the fixed image (`c63f440`). See [`2026-12-16-canary-checkout-500.md`](postmortems/2026-12-16-canary-checkout-500.md).

### Q2: How did you authenticate GitHub Actions to AWS without storing long-lived AWS access keys?
- Provisioned an IAM OIDC identity provider (`token.actions.githubusercontent.com`) in `infra/00-bootstrap` binding trust policies to the repository's post-July-2026 immutable `sub` claim (`@owner_id/@repo_id`) and two separate least-privilege roles: `liveops-github-session-deploy` and an independent `liveops-github-session-teardown`.
- Workflows only receive short-lived STS tokens inside manual `workflow_dispatch` runs protected by the GitHub Environment `aws-session-ap-southeast-2` required reviewer gate; routine push/PR CI never has AWS credentials.

### Q3: How do you prevent public portfolio visitors or bots from triggering `500` errors or exhausting AWS Free credits?
- **Resting state is 100% static:** The public dashboard on GitHub Pages runs in `Offline / Recorded` mode consuming static JSON under `docs/evidence/` and `public/data/`, triggering zero AWS requests.
- **During live AWS sessions:** Public `POST /checkout` strips `X-LiveOps-Fault-Mode` and `X-LiveOps-Test-Token` at API Gateway (validated by the public spoof test returning `HTTP 200`), while `POST /test/checkout` requires a Cognito MFA JWT (anonymous calls return `HTTP 401`). `control-api` adds an atomic DynamoDB cooldown/daily-cap lock (`5-minute` cooldown, `10` runs/day) while keeping emergency `rollback` unlocked even during cooldown.

### Q4: How did you ensure the `2.993s` rollback recovery time wasn't distorted by lucky hits to the 90% stable pool?
- Recovery was strictly measured from `t0` (first observed `HTTP 500` from `v5` on the authenticated fault probe at `17:54:25.172Z`) through the Lambda alias update (`17:54:27.306Z`) to `t1` (the first `HTTP 200` on the replayed fault probe strictly **after** `live` pointed `100%` to `v4` at `17:54:28.166Z`), and then confirmed by `10/10` consecutive `HTTP 200` follow-up probes on `v4` (`0` errors).

### Q5: How do Argo CD `selfHeal` and Kubernetes HPA work together without overwriting each other's replica count?
- The Argo CD `Application` manifest ([`demo-api-application.yaml`](../gitops/argocd/demo-api-application.yaml)) sets `ignoreDifferences` on `apps/Deployment` `/spec/replicas` alongside `RespectIgnoreDifferences=true`.
- That lets Kubernetes HPA freely scale `liveops-demo-api` from `2 -> 4` replicas during high CPU (`190%` peak under `200 RPS` k6 burst) while Argo CD keeps `SyncStatus=Synced`—yet when non-ignored fields like `resources.limits.cpu` (`150m -> 250m`) drift out of band, Argo CD `selfHeal=true` still reverts them automatically in `2.757s`.

### Q6: Why did you choose Serverless + local `kind` and skip Phase 2B EKS?
- An EKS control plane alone costs `$0.10/hr` (~`$73/month` if left running) plus worker EC2/NAT costs and requires 15–20 minutes to spin up and tear down.
- Because the portfolio objective was demonstrating real cloud canary rollback, OIDC security, IaC teardown, GitOps reconciliation, HPA autoscaling, and Prometheus/Grafana observability without wasting Free credits, **Phase 1D on AWS Lambda (`ap-southeast-2`) + Phase 2A on local `kind`** proved every architectural control while keeping total AWS credit deduction to **`$0.016305 USD`** (**THB 0 cash**) and preserving **`$139.983695 USD`** in Free credits.
