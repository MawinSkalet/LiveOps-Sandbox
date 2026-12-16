output "state_bucket_name" {
  description = "Private S3 bucket name for Terraform state."
  value       = aws_s3_bucket.tf_state.bucket
}

output "state_kms_key_arn" {
  description = "KMS key ARN encrypting Terraform state."
  value       = aws_kms_key.tf_state.arn
}

output "oidc_provider_arn" {
  description = "GitHub Actions IAM OIDC provider ARN."
  value       = local.oidc_arn
}

output "deploy_role_arn" {
  description = "IAM role ARN assumed by the protected session-deploy workflow."
  value       = aws_iam_role.github_session_deploy.arn
}

output "teardown_role_arn" {
  description = "IAM role ARN assumed by the independent session-teardown workflow."
  value       = aws_iam_role.github_session_teardown.arn
}
