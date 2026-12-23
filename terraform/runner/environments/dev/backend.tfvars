# terraform/runner/environments/dev/backend.tfvars
# The bucket name is account-specific and is passed by scripts/runner-common.sh
key    = "runner/dev/terraform.tfstate"
region = "us-west-2"
