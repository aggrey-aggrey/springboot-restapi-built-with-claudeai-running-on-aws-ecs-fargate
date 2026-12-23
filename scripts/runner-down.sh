#!/bin/bash
# scripts/runner-down.sh
#
# Routes CI back to GitHub-hosted runners, removes the runner from GitHub,
# then destroys the EC2 instance and its resources.
#
# Usage: ./scripts/runner-down.sh [dev] [extra terraform destroy args, e.g. -auto-approve]
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/runner-common.sh" "${1:-dev}"
shift || true

# Switch CI back first, so no new jobs are queued for this runner
gh variable set USE_SELF_HOSTED --body false --repo "$REPO"
echo "USE_SELF_HOSTED=false: new jobs will use GitHub-hosted runners."

tf_init

RUNNER_NAME=$(tf output -raw runner_name 2>/dev/null || true)
if [ -n "$RUNNER_NAME" ]; then
    RUNNER_ID=$(runner_field "$RUNNER_NAME" id)
    if [ -n "$RUNNER_ID" ]; then
        echo "Removing runner $RUNNER_NAME from GitHub..."
        if ! gh api -X DELETE "repos/$REPO/actions/runners/$RUNNER_ID" >/dev/null; then
            echo "Error: couldn't remove the runner. It may still be running a job;"
            echo "wait for the job to finish (or cancel it) and run this script again."
            exit 1
        fi
    else
        echo "Runner $RUNNER_NAME is not registered in GitHub; skipping."
    fi
fi

tf destroy -var-file="$ENV_DIR/terraform.tfvars" "$@"

echo ""
echo "Runner destroyed."
