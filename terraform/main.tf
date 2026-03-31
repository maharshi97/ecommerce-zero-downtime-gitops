# ─────────────────────────────────────────────
# Root Terraform Configuration
# E-Commerce Zero-Downtime GitOps Infrastructure
# ─────────────────────────────────────────────

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.40"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.35"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "ecommerce-gitops"
      Environment = var.environment
      ManagedBy   = "terraform"
      Owner       = "maharshi-pathak"
    }
  }
}

# ─────────────────────────────────────────────────────────────
# Kubernetes Provider — Configures kubectl-like access to EKS
# Uses the EKS cluster endpoint and certificate authority data
# along with a short-lived token from aws eks get-token for
# secure, credential-free authentication.
# ─────────────────────────────────────────────────────────────
provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority)

  # Generate a short-lived authentication token using the AWS CLI
  # This avoids storing long-lived credentials and rotates automatically
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name]
  }
}

# ─────────────────────────────────────────────────────────────
# Helm Provider — Deploys Helm charts into EKS
# Uses the same authentication mechanism as the Kubernetes
# provider to ensure consistent access control.
# ─────────────────────────────────────────────────────────────
provider "helm" {
  kubernetes {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority)

    exec {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name]
    }
  }
}

# ─────────────────────────────────────────────
# VPC Module — Network foundation
# 3 public + 3 private subnets across 3 AZs
# ─────────────────────────────────────────────
module "vpc" {
  source = "./modules/vpc"

  cluster_name = var.cluster_name
  environment  = var.environment
  vpc_cidr     = var.vpc_cidr
  aws_region   = var.aws_region
}

# ─────────────────────────────────────────────
# EKS Module — Kubernetes cluster
# Managed node group with OIDC for IRSA
# ─────────────────────────────────────────────
module "eks" {
  source = "./modules/eks"

  cluster_name       = var.cluster_name
  environment        = var.environment
  kubernetes_version = var.kubernetes_version
  vpc_id             = module.vpc.vpc_id
  private_subnet_ids = module.vpc.private_subnet_ids
  node_instance_types = var.node_instance_types
  node_desired_size  = var.node_desired_size
  node_min_size      = var.node_min_size
  node_max_size      = var.node_max_size
}

# ─────────────────────────────────────────────
# ECR Module — Container registry
# Image scanning + lifecycle policies
# ─────────────────────────────────────────────
module "ecr" {
  source = "./modules/ecr"

  repository_name = "ecommerce-api"
  environment     = var.environment
}
