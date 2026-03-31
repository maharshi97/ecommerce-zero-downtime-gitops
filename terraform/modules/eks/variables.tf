# ─────────────────────────────────────────────────────────────
# EKS Module Variables
# ─────────────────────────────────────────────────────────────

variable "cluster_name" {
  description = "Name of the EKS cluster. Used for resource naming, tagging, and Kubernetes context identification."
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

variable "kubernetes_version" {
  description = "Kubernetes version for the EKS cluster. Must be a version supported by AWS EKS."
  type        = string
  default     = "1.29"

  validation {
    condition     = can(regex("^1\\.(2[7-9]|[3-9][0-9])$", var.kubernetes_version))
    error_message = "Kubernetes version must be 1.27 or higher (e.g., 1.29, 1.30)."
  }
}

variable "vpc_id" {
  description = "ID of the VPC where the EKS cluster will be deployed. Must have DNS support and DNS hostnames enabled."
  type        = string
}

variable "private_subnet_ids" {
  description = "List of private subnet IDs for EKS worker nodes and control plane ENIs. Must span at least 2 AZs."
  type        = list(string)

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "At least 2 private subnets in different AZs are required for EKS high availability."
  }
}

variable "node_instance_types" {
  description = "List of EC2 instance types for the managed node group. Multiple types improve Spot availability."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_desired_size" {
  description = "Desired number of worker nodes in the managed node group. Must be between min_size and max_size."
  type        = number
  default     = 2

  validation {
    condition     = var.node_desired_size >= 1
    error_message = "Desired node count must be at least 1."
  }
}

variable "node_min_size" {
  description = "Minimum number of worker nodes. The cluster autoscaler will not scale below this value."
  type        = number
  default     = 1

  validation {
    condition     = var.node_min_size >= 1
    error_message = "Minimum node count must be at least 1."
  }
}

variable "node_max_size" {
  description = "Maximum number of worker nodes. The cluster autoscaler will not scale above this value."
  type        = number
  default     = 5

  validation {
    condition     = var.node_max_size >= 1
    error_message = "Maximum node count must be at least 1."
  }
}
