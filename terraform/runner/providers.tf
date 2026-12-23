# terraform/runner/providers.tf
terraform {
  # 1.10+ is required for S3 native state locking (use_lockfile)
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    # bucket is passed at init time by scripts/runner-common.sh;
    # key and region come from environments/<env>/backend.tfvars
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge(var.tags, {
      Environment = var.environment
      Project     = var.app_name
      Component   = "github-actions-runner"
    })
  }
}
