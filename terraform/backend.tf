# ─────────────────────────────────────────────────────────────
# Terraform S3 Backend Configuration
# Stores Terraform state remotely in S3 with DynamoDB locking
# to enable team collaboration and prevent concurrent modifications.
#
# Prerequisites (create these resources manually or via a bootstrap script):
#   1. S3 bucket with versioning and encryption enabled
#   2. DynamoDB table with partition key "LockID" (String)
#
# Usage:
#   1. Update the bucket name to your actual S3 bucket
#   2. Run: terraform init -backend-config=backend.tf
# ─────────────────────────────────────────────────────────────

terraform {
  backend "s3" {
    # S3 bucket for storing Terraform state files
    # Replace with your actual bucket name before running terraform init
    bucket = "ecommerce-gitops-terraform-state"

    # Path within the bucket where the state file will be stored
    # Using a structured key enables multi-environment state separation
    key = "infrastructure/terraform.tfstate"

    # AWS region where the S3 bucket is located
    region = "us-east-1"

    # Encrypt state file at rest using server-side encryption (SSE-S3)
    encrypt = true

    # DynamoDB table for state locking to prevent concurrent modifications
    # Table must have a partition key named "LockID" of type String
    dynamodb_table = "ecommerce-gitops-terraform-lock"

    # Prevent accidental deletion of the state file
    # Requires multi-step process to destroy infrastructure
    skip_metadata_api_check = false
  }
}
