#!/bin/bash
# scripts/runner-common.sh
#
# Shared setup for runner-up.sh and runner-down.sh. Source it, don't run it:
#   source "$(dirname "${BASH_SOURCE[0]}")/runner-common.sh" "$ENV"

APP_NAME="author-books-api"

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
PROJECT_ROOT="$( cd "$SCRIPT_DIR/.." && pwd )"
TF_DIR="$PROJECT_ROOT/terraform/runner"

# Check if environment is provided
ENV=${1:-dev}
ENV_DIR="environments/$ENV"
if [ ! -d "$TF_DIR/$ENV_DIR" ]; then
    echo "Error: no runner configuration for '$ENV' at terraform/runner/$ENV_DIR"
    exit 1
fi

# Check required tools and logins
for cmd in terraform aws gh; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: '$cmd' is not installed."
        exit 1
    fi
done

if ! ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null); then
    echo "Error: AWS CLI is not configured. Please run 'aws configure' first."
    exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
    echo "Error: GitHub CLI is not logged in. Please run 'gh auth login' first."
    exit 1
fi

REPO=$(cd "$PROJECT_ROOT" && gh repo view --json nameWithOwner --jq .nameWithOwner)
export TF_VAR_github_repository="$REPO"

# State bucket (created once by setup-runner-backend.sh; keep the name in sync)
STATE_BUCKET="$APP_NAME-tfstate-$ACCOUNT_ID"
if ! aws s3api head-bucket --bucket "$STATE_BUCKET" >/dev/null 2>&1; then
    echo "Error: state bucket $STATE_BUCKET not found."
    echo "Run ./scripts/setup-runner-backend.sh once to create it."
    exit 1
fi

# Run terraform in the runner module. cd instead of -chdir, because Git Bash
# on Windows doesn't always convert paths inside -chdir=...
tf() {
    (cd "$TF_DIR" && terraform "$@")
}

tf_init() {
    echo "Initializing Terraform (state: s3://$STATE_BUCKET)..."
    tf init -input=false -reconfigure \
        -backend-config="$ENV_DIR/backend.tfvars" \
        -backend-config="bucket=$STATE_BUCKET" >/dev/null
}

# Prints the GitHub runner field (e.g. id, status) for the named runner
runner_field() {
    gh api "repos/$REPO/actions/runners" --paginate \
        --jq ".runners[] | select(.name == \"$1\") | .$2"
}
