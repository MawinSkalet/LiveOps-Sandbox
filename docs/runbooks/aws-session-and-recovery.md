# AWS Session Deployment and Failure Recovery Runbook

This runbook documents the deployment sequence, offline local rehearsal, and recovery procedure for failed or interrupted temporary AWS sessions (`Phase 1C` / `Phase 1D`) in `ap-southeast-2` (Sydney).

## 1. Required Deployment Order (Never Reference Missing ECR Digests)

AWS Lambda (`package_type = "Image"`) rejects creation if the referenced ECR image digest does not exist yet. Always follow this strict sequence:

1. **One-time Bootstrap (`infra/00-bootstrap`):**
   - Run with short-lived operator credentials to create the encrypted S3 state bucket, KMS key, GitHub OIDC provider, `liveops-github-session-deploy`, and `liveops-github-session-teardown`.
   - Store the resulting `state_bucket_name`, `deploy_role_arn`, and `teardown_role_arn` as GitHub repository/environment variables (`TF_STATE_BUCKET`, `AWS_DEPLOY_ROLE_ARN`, `AWS_TEARDOWN_ROLE_ARN`).
2. **Free Plan & Credit Eligibility Gate:**
   - Before every session, verify `aws freetier get-account-plan-state --region us-east-1` returns `accountPlanType == "FREE"` and `accountPlanStatus == "ACTIVE"`, check remaining credit and expiration in AWS Billing, and confirm target region `ap-southeast-2` (Organization SCP `p-xom5e7tv` / `p-rskx9vb4` restricts this Free Plan account to `ap-southeast-2` while `ap-southeast-7` is `not-opted-in`; verified quotas: Lambda concurrency `10`, Fargate On-Demand vCPU `30`, VPCs `5`).
3. **Stage 1 (`infra/01-foundation`, `enable_runtime = false`):**
   - Provisions the session KMS key and immutable ECR repository `liveops-demo-api-<session_id>`.
4. **Build, Trivy Scan & Push Both Images:**
   - Build `v1.0.0-stable` and `v1.1.0-candidate`, scan both with Trivy (`CRITICAL,HIGH`), push to ECR, and capture exact `@sha256:...` digests.
5. **Stage 2 (`infra/01-foundation`, `enable_runtime = true`):**
   - Creates Lambda pinned to the stable `@sha256:...` digest, publishes initial `live` alias at **100% stable**, and deploys API Gateway, Cognito (MFA + `operators` group), DynamoDB lock table, ECS Fargate `k6` task, and CloudWatch alarms.
6. **Publish Candidate at 0% Traffic:**
   - Publish `v1.1.0-candidate` via `aws lambda update-function-code --image-uri <candidate_digest> --publish` without updating the `live` alias, leaving production traffic at `100% stable / 0% candidate` until the operator starts the canary test.

## 2. Offline Local Rehearsal (Zero AWS Spend)

Rehearse Terraform checks, Trivy IaC scans, unit tests, and control-plane authorization/lock behavior locally:

```powershell
make tf-validate
make test-api
make test-control
make dashboard-test
make local-up
make local-rehearsal
make local-smoke
make local-down
```

`make local-rehearsal` verifies live against `http://localhost:8083`:
- Anonymous `POST /control/traffic` -> `401 Unauthorized`
- Authenticated `POST /control/load-test/start` -> `202 Accepted`
- Duplicate `POST /control/load-test/start` while active -> `409 Conflict`
- Authenticated `POST /control/rollback` while active -> `200 OK` (`100% stable / 0% candidate`)
- Authenticated `POST /control/load-test/stop` -> `200 OK`
- Immediate restart during 5-minute cooldown -> `429 Too Many Requests`

## 3. Recovery Procedure for a Failed Deployment or Interrupted Workflow

If `.github/workflows/session-deploy.yml` fails mid-run or is cancelled/interrupted:

1. **Do NOT delete `infra/00-bootstrap` or the S3 state bucket.** Keep private Terraform state intact until cleanup is verified.
2. **Stop running ECS Fargate tasks immediately:**
   - Run `.github/workflows/session-teardown.yml` with the exact `session_id` (note: teardown is NEVER gated by Free plan/credit checks).
3. **If Terraform fails with a stale S3 lock (`Error acquiring the state lock`):**
   - Verify no active `session-deploy` or `session-teardown` workflow run is executing for that `session_id`.
   - Inspect the `.tflock` object alongside `liveops-sandbox/01-foundation/<session_id>.tfstate` in `$TF_STATE_BUCKET`.
   - Only after confirming no Terraform process is running, remove the stale lockfile object or run `terraform force-unlock <LOCK_ID>`, then re-run `session-teardown.yml`.
4. **Verify Zero Remaining Resources:**
   - Confirm `scripts/aws-inventory-check.sh` exits `0` (`0` tagged resources, `0` ECS tasks, `0` Lambda functions, `0` HTTP APIs, `0` ECR repos, `0` DynamoDB tables, `0` VPCs/EIPs/EBS volumes, `0` log groups).
   - If `aws-inventory-check.sh` reports any leftover ARN/ID, delete that specific resource manually using `SessionId` tag verification, then re-run `scripts/aws-inventory-check.sh` until clean.
5. **Reconcile Billing:**
   - Check AWS Cost Explorer once billing metrics settle and record pre-credit usage vs. `0 THB` out-of-pocket spend in the session evidence record.
