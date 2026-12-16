terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.90"
    }
  }

  backend "s3" {
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project      = "LiveOps-Sandbox"
      ManagedBy    = "Terraform"
      Layer        = "01-foundation"
      SessionId    = var.session_id
      ExpiresAtUtc = var.expires_at_utc
    }
  }
}
