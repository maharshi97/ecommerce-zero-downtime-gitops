# ─────────────────────────────────────────────────────────────
# VPC Module Variables
# ─────────────────────────────────────────────────────────────

variable "cluster_name" {
  description = "Name of the EKS cluster. Used for resource naming and Kubernetes discovery tags."
  type        = string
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

variable "vpc_cidr" {
  description = "CIDR block for the VPC. Must be large enough to accommodate 6 subnets (3 public + 3 private). A /16 provides 65,536 addresses."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid CIDR block (e.g., 10.0.0.0/16)."
  }
}

variable "aws_region" {
  description = "AWS region where the VPC will be created. Must have at least 3 Availability Zones."
  type        = string
  default     = "us-east-1"
}
