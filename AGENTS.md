# LiveOps Sandbox

Reply to the user in Thai. Write project plans and repository documentation in English.

Read [the delivery plan](docs/delivery-plan.md) for phase order and completion criteria, and [the AWS project plan](docs/aws-plan.md) for architecture and budget decisions. This is a Cloud, DevOps and SRE internship portfolio for a developer in Thailand. AWS Asia Pacific (Sydney) `ap-southeast-2` is the verified active region for temporary AWS sessions (Organization SCP `p-xom5e7tv` / `p-rskx9vb4` restricts the active Free Plan account to `ap-southeast-2` while `ap-southeast-7` remains `not-opted-in`).

## Budget and project decisions

- The user has a strict **THB 0 out-of-pocket budget**. Treat AWS account eligibility and credit balance as unverified until checked. Never upgrade the account, enable paid-only features or assume permission to spend money.
- The user wants to preserve AWS credits as much as possible. Default to zero live AWS resources, local development and GitHub Pages. Deploy to AWS only for short, planned tests or demonstrations after checking the active Free account plan and remaining credit. Keep teardown available and verify it.
- Keep the demo API small. Build one immutable image for Lambda and EKS. Deliver the serverless release and rollback demo first. The EKS arena is optional, temporary and separately managed.
- Use real telemetry. Label recorded evidence with its timestamp and commit. Never simulate live cloud activity or report tests, deployments or savings that have not been verified.
- Keep privileged actions private. Use short-lived credentials and GitHub Actions OIDC. Never commit secrets, Terraform state or unredacted logs.
