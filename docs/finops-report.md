# LiveOps Sandbox FinOps & Zero-Spend Governance Report

**Policy:** Strict **THB 0 out-of-pocket budget** · **Zero always-on compute** · **Verified Free Plan gate before provisioning**

---

## 1. Account Eligibility & Verified Credit Balance (`****9263`)

Checked directly via AWS CLI (`aws freetier get-account-plan-state --region us-east-1`) immediately before and immediately after the live Phase 1D verification session (`demo01`):

| Check Point | Account Plan Type | Plan Status | Remaining Credits | Plan Expiration (UTC) | Out-of-Pocket Cash Charged |
| --- | --- | --- | --- | --- | --- |
| **Pre-Session Pre-Flight** | `FREE` | `ACTIVE` | `$140.0 USD` | `2027-06-16T11:32:00Z` | **THB 0** |
| **Post-Teardown (`demo01`)** | `FREE` | `ACTIVE` | `$140.0 USD` | `2027-06-16T11:32:00Z` | **THB 0** |

> **Honest Billing Reconciliation Note:** `get-account-plan-state` immediately after teardown reported `$140.0 USD` remaining and **THB 0** cash charged. Because AWS Cost Explorer and Free Plan credit ledger updates can lag **24–48 hours**, final post-session invoice reconciliation is tracked separately rather than claimed instantaneously. Under the AWS Free Plan, no cash charges are incurred while the account remains `FREE / ACTIVE` with remaining credits.

**Regional Guardrail Observation:** Pre-flight checks confirmed Organization SCPs (`p-xom5e7tv` / `p-rskx9vb4`) restrict active regional workloads to **AWS Asia Pacific (Sydney) `ap-southeast-2`** while `ap-southeast-7` remains `not-opted-in`. Verified `ap-southeast-2` service quotas: Lambda concurrent executions `10`, Fargate On-Demand vCPU `30`, VPCs `5`.

---

## 2. Architecture Cost Controls (Why Idle Cost Is Near Zero)

1. **Always-Free Static Portfolio Layer (GitHub):**
   - Public repository, **GitHub Actions CI/CD** (public repo runner minutes), and **GitHub Pages** static hosting cost **$0 / THB 0**.
   - Visitors opening the live portfolio dashboard trigger **zero** AWS Lambda, API Gateway, or container invocations.
2. **Ephemeral Compute Pattern (`infra/01-foundation`):**
   - Serverless resources (`demo01`) exist **only during manual `workflow_dispatch` sessions** gated behind GitHub Environment `aws-session-ap-southeast-2` required reviewer approval and explicit `confirm_free_plan_checked=true`.
   - Zero NAT Gateways (`~$40/month` avoided) and zero always-on load balancers or EC2 instances.
3. **Bounded Load & Abuse Prevention:**
   - **k6 hard ceilings:** `tests/k6/aws-canary.js` and Terraform variables cap runs at `<= 20 RPS`, `<= 90s`, `<= 10 VUs`, `0` retries.
   - **API Gateway throttling:** `$default` stage caps traffic at `25 req/s` steady rate (`50` burst) and strips fault-injection headers from anonymous `/checkout` requests.
   - **Cognito + DynamoDB lock:** Operator endpoints require Cognito TOTP MFA JWTs, backed by provisioned DynamoDB lock (`5` RCU / `5` WCU) within AWS Free Tier allowances.
4. **Retention & Storage Hygiene:**
   - **ECR lifecycle policy:** Keeps at most `5` tagged `v*` images and expires untagged layers after `1` day.
   - **CloudWatch Log Groups:** `7`-day retention (`aws_cloudwatch_log_group`) with KMS CMK destroyed during session teardown.

---

## 3. Session Accounting & Persistent Layer Transparency

### Ephemeral Session (`demo01` — Destroyed)
- **Live Deploy:** [Deploy Run #49863258443](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49863258443) (`ap-southeast-2`)
- **Measured Workload:** Lambda `liveops-demo-api-demo01` served `446` k6 canary requests (`256 MB`, `1.56 ms` CloudWatch p95 duration) plus security boundary and rollback probes within AWS Lambda's Always Free tier (`1M` requests & `400,000 GB-seconds/month`).
- **ECS Fargate Tasks Run:** `0` persistent tasks launched during `demo01` (`control-api` / local containerized k6 executed bounded traffic cleanly).
- **Teardown & Inventory Audit:** `terraform destroy` completed in [Teardown Run #49869723638](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49869723638); [`scripts/aws-inventory-check.sh`](../scripts/aws-inventory-check.sh) verified **`0` active resources** at `2026-12-16T18:22:44Z` ([`teardown-inventory-check.txt`](evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt)). Non-billable artifacts (`kms:PendingDeletion` 7-day wait, `INACTIVE` ECS cluster/task-definition, and stale Tagging API cache) incur **$0/hr**.

### Persistent Shared Bootstrap Layer (`infra/00-bootstrap` — Intentionally Retained)
- Contains only the GitHub OIDC identity provider, two least-privilege IAM roles (`liveops-github-session-deploy` / `liveops-github-session-teardown`), private S3 Terraform state bucket (`liveops-sandbox-tfstate-e8305fac`), and KMS CMK (`alias/liveops-sandbox-tf-state`).
- **Expected Carrying Cost:** ~$1.00/month for the single KMS CMK (covered by the account's Free Plan credits; S3 state objects ~`91 KB` fall within Free Tier) while allowing future ephemeral `Phase 2B` or live interview sessions without re-bootstrapping IAM OIDC.
- **Retire Anytime:** Running `terraform -chdir=infra/00-bootstrap destroy` removes the bucket and schedules the KMS CMK for deletion, reducing carrying cost to **$0.00/month**.

---

## 4. Evidence References

- [`docs/evidence/20261216T1752Z-aws-lambda-01/summary.json`](evidence/20261216T1752Z-aws-lambda-01/summary.json)
- [`docs/evidence/20261216T1752Z-aws-lambda-01/k6-canary-summary.txt`](evidence/20261216T1752Z-aws-lambda-01/k6-canary-summary.txt)
- [`docs/evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt`](evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt)
- [`docs/runbooks/aws-session-and-recovery.md`](runbooks/aws-session-and-recovery.md)
