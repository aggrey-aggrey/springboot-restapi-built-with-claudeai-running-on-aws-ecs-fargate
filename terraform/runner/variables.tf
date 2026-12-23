# terraform/runner/variables.tf

# Core Variables
variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-west-2"
}

variable "environment" {
  description = "Environment (dev/prod)"
  type        = string
}

variable "app_name" {
  description = "Application name"
  type        = string
}

# GitHub Variables
variable "github_repository" {
  description = "Repository the runner registers with, as owner/name (set by scripts/runner-up.sh)"
  type        = string
}

variable "runner_token" {
  description = "Short-lived runner registration token (set by scripts/runner-up.sh; expires after 1 hour)"
  type        = string
  sensitive   = true
  default     = ""
}

variable "runner_version" {
  description = "GitHub Actions runner version, e.g. 2.330.0. Empty installs the latest release."
  type        = string
  default     = ""
}

variable "runner_labels" {
  description = "Extra runner labels (self-hosted, linux and x64 are added by GitHub automatically)"
  type        = list(string)
  default     = ["ec2"]
}

# Instance Variables
variable "instance_type" {
  description = "EC2 instance type (Maven + Docker builds need about 4 GB RAM)"
  type        = string
  default     = "t3.medium"
}

variable "root_volume_size" {
  description = "Root volume size in GiB"
  type        = number
  default     = 30
}

variable "max_lifetime_hours" {
  description = "Instance powers itself off after this many hours, in case it is never destroyed"
  type        = number
  default     = 4
}

# Tags
variable "tags" {
  description = "Default tags for all resources"
  type        = map(string)
  default     = {}
}
