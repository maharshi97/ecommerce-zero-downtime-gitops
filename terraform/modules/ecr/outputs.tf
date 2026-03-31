# ─────────────────────────────────────────────────────────────
# ECR Module Outputs
# ─────────────────────────────────────────────────────────────

output "repository_url" {
  description = "The full URL of the ECR repository. Used in CI/CD pipelines to tag and push container images (e.g., <account>.dkr.ecr.<region>.amazonaws.com/<repo>)."
  value       = aws_ecr_repository.main.repository_url
}

output "repository_arn" {
  description = "The ARN of the ECR repository. Used for IAM policy resource constraints and cross-account access configuration."
  value       = aws_ecr_repository.main.arn
}

output "repository_name" {
  description = "The name of the ECR repository. Used for referencing the repository in lifecycle policies and CI/CD configuration."
  value       = aws_ecr_repository.main.name
}

output "registry_id" {
  description = "The AWS account ID of the ECR registry. Used for docker login authentication with 'aws ecr get-login-password'."
  value       = aws_ecr_repository.main.registry_id
}
