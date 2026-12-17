variable "aws_region" {
  description = "Primary AWS region for optional temporary EKS arena sessions."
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
  description = "Planned UTC teardown timestamp (RFC3339) applied to all EKS arena resource tags."
  type        = string

  validation {
    condition     = can(regex("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z$", var.expires_at_utc))
    error_message = "expires_at_utc must be formatted as YYYY-MM-DDTHH:MM:SSZ."
  }
}

variable "kubernetes_version" {
  description = "Amazon EKS Kubernetes control plane version."
  type        = string
  default     = "1.31"
}

variable "node_instance_type" {
  description = "Managed node group EC2 instance type sized for small bounded arena sessions."
  type        = string
  default     = "m7i-flex.large"
}

variable "node_desired_size" {
  description = "Desired number of managed nodes (1 for rehearsal, 2 for interview demo)."
  type        = number
  default     = 1

  validation {
    condition     = var.node_desired_size >= 1 && var.node_desired_size <= 2
    error_message = "node_desired_size must stay between 1 and 2 to control session spend."
  }
}

variable "enable_public_endpoint" {
  description = "Keep false by default; enable only for a short session restricted by allowed_operator_cidrs."
  type        = bool
  default     = false
}

variable "allowed_operator_cidrs" {
  description = "Operator CIDR blocks allowed if enable_public_endpoint is true (never 0.0.0.0/0)."
  type        = list(string)
  default     = ["198.51.100.1/32"]

  validation {
    condition     = length(var.allowed_operator_cidrs) > 0 && !contains(var.allowed_operator_cidrs, "0.0.0.0/0")
    error_message = "allowed_operator_cidrs must not include 0.0.0.0/0."
  }
}
