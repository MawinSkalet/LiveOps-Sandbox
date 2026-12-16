variable "aws_region" {
  description = "Primary AWS region for LiveOps Sandbox."
  type        = string
  default     = "ap-southeast-2"
}

variable "github_owner" {
  description = "GitHub repository owner allowed to assume OIDC roles."
  type        = string
  default     = "MawinSkalet"
}

variable "github_repo" {
  description = "GitHub repository name allowed to assume OIDC roles."
  type        = string
  default     = "LiveOps-Sandbox"
}

variable "github_owner_id" {
  description = "Immutable GitHub numeric owner ID for post-July-2026 OIDC sub claims (leave empty for legacy name-only format)."
  type        = string
  default     = "178024917"
}

variable "github_repo_id" {
  description = "Immutable GitHub numeric repository ID for post-July-2026 OIDC sub claims (leave empty for legacy name-only format)."
  type        = string
  default     = "1499072312"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name for private Terraform remote state."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be a valid lowercase S3 bucket name (3-63 chars)."
  }
}

variable "deploy_environment_name" {
  description = "Protected GitHub Actions environment name required for AWS session deployments."
  type        = string
  default     = "aws-session-ap-southeast-2"
}

variable "create_oidc_provider" {
  description = "Whether to create the GitHub Actions OIDC provider in IAM."
  type        = bool
  default     = true
}

variable "existing_oidc_provider_arn" {
  description = "Existing GitHub OIDC provider ARN when create_oidc_provider is false."
  type        = string
  default     = ""
}
