# Incident Postmortem: Controlled Canary Defect (`HTTP 500`) & Rapid Alias Rollback (`2026-12-16`)

- **Run ID:** [`20261216T1752Z-aws-lambda-01`](../evidence/20261216T1752Z-aws-lambda-01/summary.json)
- **Environment:** AWS Lambda (`liveops-demo-api-demo01`) + API Gateway HTTP API (`ap-southeast-2`, Sydney)
- **Session ID / Account:** `demo01` / `****9263`
- **Commit Under Test:** `c63f440` ([Deploy Run #49863258443](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49863258443))
- **Severity:** Controlled Canary Drill (`SEV-3` simulation; **zero impact to unauthenticated public traffic**)
- **Measured Recovery Time:** **`2.993s`** (from first observed `HTTP 500` on `v1.1.0-candidate` to first recovered `HTTP 200` on `v1.0.0-stable`)

---

## 1. Executive Summary

During the Phase 1D live AWS canary release drill on `2026-12-16`, candidate Lambda version `v5` (`v1.1.0-candidate`, `sha256:3bc8e40d477bb354dbd46fd539abe751a5bdd69cfeb404cf90b7b6dc285b4278`) received a **10% configured alias weight** (`live` -> `90% v4 / 10% v5`) while `v4` (`v1.0.0-stable`, `sha256:d0f581da4a2371a60b4381f0a028be966f46cc748c042b7adb6d4f208bcf9d34`) served the remaining **90%**.

Across a bounded `15 RPS`, `30s` k6 canary run (`446` total requests, `0` retries), `400` requests (`89.7%`) executed on `v4` and `46` requests (`10.3%`) executed on `v5` with `1,784/1,784` checks passing (`p50=256.01 ms`, `p95=268.47 ms`). Immediately afterward, an authenticated Cognito MFA operator fault probe targeted `POST /test/checkout` and triggered the deliberate candidate failure (`HTTP 500` on attempt `#12`, `executed=5`, request ID `req_169a44833c979960`). The Lambda `live` alias was immediately rolled back to `100% v4`, restoring `HTTP 200` responses in **`2.993s`**, confirmed by **`10/10`** consecutive follow-up probes on `v1.0.0-stable`.

---

## 2. Impact & Blast Radius Analysis

| Surface | Exposure During Canary (`90% v4 / 10% v5`) | Verified Evidence |
| --- | --- | --- |
| **Public Visitors (`POST /checkout`)** | **Zero unintended 500s.** API Gateway stripped spoofed `X-LiveOps-Fault-Mode` and `X-LiveOps-Test-Token` headers before invoking Lambda (`HTTP 200`). | [`summary.json`](../evidence/20261216T1752Z-aws-lambda-01/summary.json) |
| **Unauthenticated Callers (`POST /test/checkout`)** | **Blocked at edge (`HTTP 401`).** Protected by Amazon API Gateway Cognito JWT Authorizer. | [`summary.json`](../evidence/20261216T1752Z-aws-lambda-01/summary.json) |
| **Normal Canary Traffic (`POST /checkout`, 446 reqs)** | **`0%` error rate (`2xx=446`, `4xx=0`, `5xx=0`).** Defect activated only on explicit fault probe against `v5`. | [`k6-canary-summary.txt`](../evidence/20261216T1752Z-aws-lambda-01/k6-canary-summary.txt) |
| **Authenticated Operator Drill (`POST /test/checkout`)** | **`1` controlled `HTTP 500` observed** on attempt `#12` (`executed=5`, `req_169a44833c979960`), followed by immediate rollback. | [`summary.json`](../evidence/20261216T1752Z-aws-lambda-01/summary.json) |

---

## 3. Incident & Recovery Timeline (UTC)

| Timestamp (UTC) | Event | Outcome / Proof |
| --- | --- | --- |
| `2026-12-16T17:46:02Z` | Protected workflow `AWS Ephemeral Session Deploy` triggered ([Run #49863258443](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49863258443)) | Built & scanned immutable images, provisioned `demo01`, alias `live` set to `100% v4`, `v5` at `0%` |
| `2026-12-16T17:52:43Z` | Verification session started (`20261216T1752Z-aws-lambda-01`) | Free Plan verified (`FREE / ACTIVE`, `$140 USD`), spoof `POST /checkout` `200`, anonymous `/test/checkout` `401`, Cognito TOTP MFA verified |
| `2026-12-16T17:53:38Z` | Weighted canary activated: `90% v4 / 10% v5` | `k6` sent `446` bounded requests (`400` on `v4`, `46` on `v5`, `p95=268.47 ms`, `1,784/1,784` checks passed) |
| `2026-12-16T17:54:25.172Z` | Authenticated operator probe hit `v5` on attempt `#12` | **`HTTP 500`** returned by `v1.1.0-candidate` (`executed=5`, `req_169a44833c979960`) |
| `2026-12-16T17:54:27.306Z` | Operator executed immediate Lambda alias rollback | `aws lambda update-alias` pinned `live` back to `100% v4`, `AdditionalVersionWeights={}` |
| `2026-12-16T17:54:28.166Z` | First post-rollback probe completed | **`HTTP 200`** on `v1.0.0-stable` (`req_c3697a948dde76ca`, **`recovery_seconds=2.993s`**) |
| `2026-12-16T17:54:29Z` | Post-rollback verification loop | **`10/10`** consecutive `HTTP 200` on `v1.0.0-stable` |
| `2026-12-16T18:22:44Z` | Ephemeral teardown & 9-category inventory check ([Run #49869723638](https://github.com/MawinSkalet/LiveOps-Sandbox/actions/runs/49869723638)) | `terraform destroy` succeeded; [`teardown-inventory-check.txt`](../evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt) exited `0` (`0` active resources) |

---

## 4. Root Cause Analysis

- **Candidate Build Configuration:** `v1.1.0-candidate` (`v5`) was compiled with `FAULT_INJECTION_ENABLED=true`, allowing authenticated requests matching `OPERATOR_TEST_HEADER=X-LiveOps-Fault-Mode: checkout-500` and `OPERATOR_TEST_TOKEN` to fail deterministically with `HTTP 500`.
- **Stable Build Safety:** `v1.0.0-stable` (`v4`) was built with `FAULT_INJECTION_ENABLED=false` and identical business logic, ensuring rollback required **zero rebuild or image push**—only an immutable alias pointer update.

---

## 5. Real Deployment Issues Resolved During Phase 1D

Live cloud testing surfaced three genuine infrastructure and runtime issues that did not fail in local Docker Compose simulation:

1. **AWS Lambda `Runtime.InvalidEntrypoint` (`13.4ms` init crash):**
   - *Cause:* CloudWatch logs and ECR layer tar inspection showed `gcr.io/distroless/static-debian12:nonroot` defaults to `WORKDIR /home/nonroot` with mode `0700` owned by `65532:65532`, whereas AWS Lambda invokes custom runtime containers under an internal sandbox UID (`sbx_user`), causing `chdir` permission failure during init.
   - *Fix (`c63f440`):* Set explicit `WORKDIR /var/task`, `--chmod=0755` on `/opt/extensions/lambda-adapter` and `/var/task/demo-api`, `CMD ["/var/task/demo-api"]`, and validated locally with `docker run --user 12345:12345` prior to re-deploy (`lambda_alias` also updated explicitly on session re-deploy).
2. **Post-July-15-2026 Immutable GitHub OIDC `sub` Claims & Least-Privilege IAM Scope:**
   - *Cause:* Newly created GitHub repositories emit `@owner_id/@repo_id` in OIDC `sub` claims, and Terraform's `default_tags` + `ap-southeast-2` resource creation required granular tagging/read permissions (`apigateway:TagResource`, `ec2:DescribeNetworkAcls`, `ec2:DescribeAvailabilityZones`).
   - *Fix (`00-bootstrap` live updates & `9450626`):* Updated IAM trust policies to bind the exact immutable `sub` claim and added missing least-privilege teardown read permissions verified via CloudTrail.
3. **AWS Resource Groups Tagging API Lag & Non-Billable Post-Destroy Artifacts:**
   - *Cause:* After `terraform destroy` succeeded in Run `#49869723638`, the inventory check flagged `INACTIVE` ECS clusters/task definitions, `PendingDeletion` KMS keys (mandatory 7-day wait), and stale Tagging API cache entries for already-deleted Cognito User Pools and EC2 Security Groups.
   - *Fix (`eab57b8`):* Updated [`scripts/aws-inventory-check.sh`](../../scripts/aws-inventory-check.sh) to verify live API state (`describe-clusters`, `describe-task-definition`, `describe-security-groups`, `describe-user-pool`, `describe-key`) and added a direct Cognito User Pool check while continuing to fail strictly on any active resource.

---

## 6. Action Items & Guardrails Verified

- [x] Keep `v1.0.0-stable` built with `FAULT_INJECTION_ENABLED=false` as the immutable rollback target.
- [x] Verify arbitrary non-65532 UID compatibility (`--user 12345:12345`) on container builds targeting AWS Lambda.
- [x] Re-run [`scripts/aws-inventory-check.sh`](../../scripts/aws-inventory-check.sh) post-destroy until `RESULT: VERIFIED CLEAN — 0 session resources remain` ([`teardown-inventory-check.txt`](../evidence/20261216T1752Z-aws-lambda-01/teardown-inventory-check.txt)).
- [x] Perform post-session AWS Cost Explorer & Free Plan credit reconciliation (`2026-12-17T10:30Z`: `$139.983695 USD` remaining credits — `$0.016305 USD` pre-credit usage, Cost Explorer `UnblendedCost`/`NetUnblendedCost = $0 USD`, **THB 0 cash charged**; `0` active `demo01` resources re-verified at `10:31Z`).
