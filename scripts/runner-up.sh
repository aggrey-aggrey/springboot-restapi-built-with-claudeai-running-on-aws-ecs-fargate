#!/bin/bash
# scripts/runner-up.sh
#
# Creates the self-hosted GitHub Actions runner on EC2, waits for it to come
# online, then routes Linux CI jobs to it (repo variable USE_SELF_HOSTED=true).
#
# Usage: ./scripts/runner-up.sh [dev] [extra terraform apply args, e.g. -auto-approve]
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/runner-common.sh" "${1:-dev}"
shift || true

# Registration tokens expire after 1 hour and can only register runners
echo "Requesting runner registration token for $REPO..."
TF_VAR_runner_token=$(gh api -X POST "repos/$REPO/actions/runners/registration-token" --jq .token)
export TF_VAR_runner_token

tf_init
tf apply -var-file="$ENV_DIR/terraform.tfvars" "$@"

RUNNER_NAME=$(tf output -raw runner_name)
echo "Waiting for $RUNNER_NAME to come online in GitHub (usually 3-5 minutes)..."
STATUS=""
for _ in $(seq 1 60); do
    STATUS=$(runner_field "$RUNNER_NAME" status)
    [ "$STATUS" = "online" ] && break
    sleep 10
done

if [ "$STATUS" != "online" ]; then
    echo "Error: runner did not come online within 10 minutes (status: ${STATUS:-not registered})."
    echo "Check the instance's boot log with:"
    echo "  $(tf output -raw bootstrap_log_command)"
    echo "USE_SELF_HOSTED was not changed, so CI keeps using GitHub-hosted runners."
    exit 1
fi

gh variable set USE_SELF_HOSTED --body true --repo "$REPO"

echo ""
echo "Runner $RUNNER_NAME is online. Linux jobs on main now run on it."
echo "Shell access: $(tf output -raw ssm_session_command)"
echo "When done:    ./scripts/runner-down.sh $ENV"
