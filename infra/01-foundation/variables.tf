variable "aws_region" {
  description = "Primary AWS region for the ephemeral serverless session."
  type        = string
  default     = "ap-southeast-2"
}

variable "session_id" {
  description = "Unique lowercase session identifier used to tag and isolate temporary resources."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]{4,32}$", var.session_id))
    error_message = "session_id must match ^[a-z0-9-]{4,32}$."
  }
}

variable "expires_at_utc" {
  description = "Planned UTC teardown timestamp (RFC3339) applied to all session resource tags."
  type        = string

  validation {
    condition     = can(regex("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z$", var.expires_at_utc))
    error_message = "expires_at_utc must be formatted as YYYY-MM-DDTHH:MM:SSZ."
  }
}

variable "enable_runtime" {
  description = "Stage 1 sets false to provision ECR first; Stage 2 sets true after stable and candidate digests are pushed."
  type        = bool
  default     = false
}

variable "stable_image_uri" {
  description = "Immutable ECR image URI with sha256 digest for the initial stable Lambda revision."
  type        = string
  default     = ""
}

variable "operator_test_token" {
  description = "Operator test header token passed to demo-api for authenticated fault probes."
  type        = string
  sensitive   = true
  default     = ""
}

variable "cors_allowed_origin" {
  description = "Allowed CORS origin for API Gateway and demo-api responses."
  type        = string
  default     = "http://localhost:5173"
}

variable "k6_rps" {
  description = "Hard upper bound requests per second for the bounded Fargate k6 task."
  type        = number
  default     = 20

  validation {
    condition     = var.k6_rps >= 1 && var.k6_rps <= 20
    error_message = "k6_rps must stay between 1 and 20."
  }
}

variable "k6_duration_sec" {
  description = "Maximum test duration in seconds for the bounded Fargate k6 task."
  type        = number
  default     = 90

  validation {
    condition     = var.k6_duration_sec >= 10 && var.k6_duration_sec <= 90
    error_message = "k6_duration_sec must stay between 10 and 90."
  }
}

variable "k6_max_vus" {
  description = "Maximum virtual users for the bounded Fargate k6 task."
  type        = number
  default     = 10

  validation {
    condition     = var.k6_max_vus >= 1 && var.k6_max_vus <= 10
    error_message = "k6_max_vus must stay between 1 and 10."
  }
}
