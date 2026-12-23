# terraform/runner/environments/dev/terraform.tfvars

# Development Environment
environment = "dev"
app_name    = "author-books-api"
aws_region  = "us-west-2"

# Runner Configuration
instance_type      = "t3.medium"
root_volume_size   = 30
max_lifetime_hours = 4
runner_labels      = ["ec2"]

tags = {
  Environment = "dev"
  Project     = "author-books-api"
  ManagedBy   = "terraform"
}
