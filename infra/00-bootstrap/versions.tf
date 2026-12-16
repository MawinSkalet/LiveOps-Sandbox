terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.90"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "LiveOps-Sandbox"
      ManagedBy = "Terraform"
      Layer     = "00-bootstrap"
    }
  }
}
