# ─────────────────────────────────────────────────────────────
# ECR Module Variables
# ─────────────────────────────────────────────────────────────

variable "repository_name" {
  description = "Name of the ECR repository. Should follow the convention: <service-name> (e.g., ecommerce-api, payment-service)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9._/-]*$", var.repository_name))
    error_message = "Repository name must start with a lowercase letter and contain only lowercase letters, numbers, dots, hyphens, underscores, and forward slashes."
  }
}

variable "environment" {
  description = "Deployment environment identifier (e.g., dev, staging, prod). Applied as a tag to all resources."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be one of: dev, staging, prod."
  }
}
