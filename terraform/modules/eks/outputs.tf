# ─────────────────────────────────────────────────────────────
# EKS Module Outputs
# ─────────────────────────────────────────────────────────────

output "cluster_endpoint" {
  description = "The API server endpoint URL for the EKS cluster. Used by kubectl, Helm, and CI/CD tools to interact with Kubernetes."
  value       = aws_eks_cluster.main.endpoint
}

output "cluster_name" {
  description = "The name of the EKS cluster. Used for aws-auth ConfigMap, kubeconfig generation, and resource tagging."
  value       = aws_eks_cluster.main.name
}

output "cluster_certificate_authority" {
  description = "Base64-encoded certificate authority data for the cluster. Required to establish TLS trust with the API server."
  value       = aws_eks_cluster.main.certificate_authority[0].data
}

output "oidc_provider_arn" {
  description = "ARN of the OIDC provider for IRSA (IAM Roles for Service Accounts). Used to create trust policies for service account IAM roles."
  value       = aws_iam_openid_connect_provider.eks.arn
}

output "oidc_provider_url" {
  description = "URL of the OIDC provider (without https:// prefix). Used in IAM trust policy conditions for IRSA."
  value       = replace(aws_eks_cluster.main.identity[0].oidc[0].issuer, "https://", "")
}

output "cluster_security_group_id" {
  description = "ID of the EKS cluster security group. Can be referenced to create additional ingress rules."
  value       = aws_security_group.eks_cluster.id
}

output "node_security_group_id" {
  description = "ID of the worker node security group. Can be referenced by RDS, ElastiCache, or other services to allow node access."
  value       = aws_security_group.eks_nodes.id
}

output "node_group_role_arn" {
  description = "ARN of the IAM role used by the managed node group. Useful for granting additional permissions to worker nodes."
  value       = aws_iam_role.eks_nodes.arn
}
