#!/bin/bash
# scripts/setup-runner-backend.sh
#
# One-time setup: creates the S3 bucket that holds the runner's Terraform
# state. Locking uses S3 native lock files, so no DynamoDB table is needed.
set -euo pipefail

# Keep in sync with STATE_BUCKET in runner-common.sh
APP_NAME="author-books-api"
REGION="us-west-2"

# Check if AWS CLI is configured
if ! ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null); then
    echo "Error: AWS CLI is not configured. Please run 'aws configure' first."
    exit 1
fi

# Account ID keeps the globally unique bucket name predictable
BUCKET_NAME="$APP_NAME-tfstate-$ACCOUNT_ID"

echo "Creating S3 bucket for Terraform state..."
if aws s3api head-bucket --bucket "$BUCKET_NAME" 2>/dev/null; then
    echo "Bucket $BUCKET_NAME already exists"
    exit 0
fi

aws s3api create-bucket \
    --bucket "$BUCKET_NAME" \
    --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION" >/dev/null

# Enable versioning, so a bad state write can be rolled back
aws s3api put-bucket-versioning \
    --bucket "$BUCKET_NAME" \
    --versioning-configuration Status=Enabled

# Enable encryption
aws s3api put-bucket-encryption \
    --bucket "$BUCKET_NAME" \
    --server-side-encryption-configuration '{
        "Rules": [
            {
                "ApplyServerSideEncryptionByDefault": {
                    "SSEAlgorithm": "AES256"
                }
            }
        ]
    }'

# Block all public access
aws s3api put-public-access-block \
    --bucket "$BUCKET_NAME" \
    --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

echo "Created s3://$BUCKET_NAME"
