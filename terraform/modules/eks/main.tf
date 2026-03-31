# ─────────────────────────────────────────────────────────────
# EKS Module — Kubernetes Cluster
# Creates a production-grade EKS cluster with managed node group,
# IAM roles with least-privilege policies, OIDC provider for
# IAM Roles for Service Accounts (IRSA), essential addons,
# and security group configuration.
# ─────────────────────────────────────────────────────────────

# Fetch the current AWS account ID and partition for constructing ARNs
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# ─────────────────────────────────────────────────────────────
# EKS Cluster IAM Role
# The control plane assumes this role to manage AWS resources
# (ENIs, security groups, etc.) on behalf of the cluster.
# ─────────────────────────────────────────────────────────────
resource "aws_iam_role" "eks_cluster" {
  name = "${var.cluster_name}-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "eks.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name        = "${var.cluster_name}-cluster-role"
    Environment = var.environment
  }
}

# Attach the AWS-managed EKS cluster policy which grants permissions
# for the control plane to manage networking and compute resources
resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
  role       = aws_iam_role.eks_cluster.name
}

# Attach the VPC Resource Controller policy which enables the cluster
# to manage ENIs for pod networking (required for security groups per pod)
resource "aws_iam_role_policy_attachment" "eks_vpc_resource_controller" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSVPCResourceController"
  role       = aws_iam_role.eks_cluster.name
}

# ─────────────────────────────────────────────────────────────
# EKS Cluster Security Group
# Controls network access to the Kubernetes API server.
# By default, restricts access and allows node communication.
# ─────────────────────────────────────────────────────────────
resource "aws_security_group" "eks_cluster" {
  name_prefix = "${var.cluster_name}-cluster-sg-"
  description = "Security group for EKS cluster control plane"
  vpc_id      = var.vpc_id

  # Allow all outbound traffic from the control plane
  # Required for communication with nodes, AWS APIs, and webhook endpoints
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name        = "${var.cluster_name}-cluster-sg"
    Environment = var.environment
  }

  # Use name_prefix with create_before_destroy to avoid downtime during updates
  lifecycle {
    create_before_destroy = true
  }
}

# Allow worker nodes to communicate with the cluster API server
resource "aws_security_group_rule" "cluster_ingress_nodes" {
  type                     = "ingress"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.eks_nodes.id
  security_group_id        = aws_security_group.eks_cluster.id
  description              = "Allow worker nodes to communicate with cluster API"
}

# ─────────────────────────────────────────────────────────────
# EKS Node Security Group
# Controls network access for worker nodes. Allows inter-node
# communication and cluster API access.
# ─────────────────────────────────────────────────────────────
resource "aws_security_group" "eks_nodes" {
  name_prefix = "${var.cluster_name}-nodes-sg-"
  description = "Security group for EKS worker nodes"
  vpc_id      = var.vpc_id

  # Allow all outbound traffic from nodes
  # Required for pulling images, reaching AWS APIs, and external services
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name                                        = "${var.cluster_name}-nodes-sg"
    Environment                                 = var.environment
    "kubernetes.io/cluster/${var.cluster_name}"  = "owned"
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Allow unrestricted communication between worker nodes
# Required for pod-to-pod networking and kube-proxy functionality
resource "aws_security_group_rule" "nodes_internal" {
  type                     = "ingress"
  from_port                = 0
  to_port                  = 65535
  protocol                 = "-1"
  source_security_group_id = aws_security_group.eks_nodes.id
  security_group_id        = aws_security_group.eks_nodes.id
  description              = "Allow inter-node communication"
}

# Allow the control plane to communicate with kubelet and pods on nodes
# Port range 1025-65535 covers kubelet (10250), node ports, and webhook callbacks
resource "aws_security_group_rule" "nodes_cluster_ingress" {
  type                     = "ingress"
  from_port                = 1025
  to_port                  = 65535
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.eks_cluster.id
  security_group_id        = aws_security_group.eks_nodes.id
  description              = "Allow control plane to reach node ports and kubelet"
}

# Allow the control plane to reach the kubelet API on port 443
# Required for metrics-server, logs, exec, and port-forward
resource "aws_security_group_rule" "nodes_cluster_https" {
  type                     = "ingress"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.eks_cluster.id
  security_group_id        = aws_security_group.eks_nodes.id
  description              = "Allow control plane to reach node HTTPS endpoints"
}

# ─────────────────────────────────────────────────────────────
# EKS Cluster
# The managed Kubernetes control plane. Logging is enabled for
# API server, audit, authenticator, controller manager, and
# scheduler to support security auditing and troubleshooting.
# ─────────────────────────────────────────────────────────────
resource "aws_eks_cluster" "main" {
  name     = var.cluster_name
  version  = var.kubernetes_version
  role_arn = aws_iam_role.eks_cluster.arn

  vpc_config {
    # Place the control plane ENIs in private subnets
    subnet_ids = var.private_subnet_ids

    security_group_ids = [aws_security_group.eks_cluster.id]

    # Enable private API endpoint so nodes communicate internally
    endpoint_private_access = true

    # Enable public access for kubectl from developer machines
    # In production, restrict public_access_cidrs to office/VPN IPs
    endpoint_public_access = true
  }

  # Enable all control plane log types for comprehensive auditing
  enabled_cluster_log_types = [
    "api",
    "audit",
    "authenticator",
    "controllerManager",
    "scheduler"
  ]

  # Ensure the IAM role policies are attached before creating the cluster
  depends_on = [
    aws_iam_role_policy_attachment.eks_cluster_policy,
    aws_iam_role_policy_attachment.eks_vpc_resource_controller,
    aws_cloudwatch_log_group.eks_cluster,
  ]

  tags = {
    Name        = var.cluster_name
    Environment = var.environment
  }
}

# CloudWatch Log Group for EKS control plane logs
# Created explicitly to control retention and prevent log accumulation
resource "aws_cloudwatch_log_group" "eks_cluster" {
  name              = "/aws/eks/${var.cluster_name}/cluster"
  retention_in_days = 30

  tags = {
    Name        = "${var.cluster_name}-eks-logs"
    Environment = var.environment
  }
}

# ─────────────────────────────────────────────────────────────
# Node Group IAM Role
# Worker nodes assume this role to pull container images,
# register with the cluster, and interact with AWS services.
# ─────────────────────────────────────────────────────────────
resource "aws_iam_role" "eks_nodes" {
  name = "${var.cluster_name}-node-group-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name        = "${var.cluster_name}-node-group-role"
    Environment = var.environment
  }
}

# Core policy allowing nodes to register with the cluster and manage pods
resource "aws_iam_role_policy_attachment" "eks_worker_node_policy" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSWorkerNodePolicy"
  role       = aws_iam_role.eks_nodes.name
}

# CNI plugin policy allowing nodes to configure pod networking (VPC ENIs)
resource "aws_iam_role_policy_attachment" "eks_cni_policy" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKS_CNI_Policy"
  role       = aws_iam_role.eks_nodes.name
}

# ECR read-only policy allowing nodes to pull container images from ECR
resource "aws_iam_role_policy_attachment" "eks_ecr_read_only" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
  role       = aws_iam_role.eks_nodes.name
}

# SSM Managed Instance policy enabling Session Manager access to nodes
# This eliminates the need for SSH keys and bastion hosts
resource "aws_iam_role_policy_attachment" "eks_ssm_managed_instance" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
  role       = aws_iam_role.eks_nodes.name
}

# ─────────────────────────────────────────────────────────────
# EKS Managed Node Group
# Uses managed node groups for automatic AMI updates, graceful
# node draining during updates, and simplified lifecycle management.
# Nodes are placed in private subnets for security.
# ─────────────────────────────────────────────────────────────
resource "aws_eks_node_group" "main" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "${var.cluster_name}-node-group"
  node_role_arn   = aws_iam_role.eks_nodes.arn
  subnet_ids      = var.private_subnet_ids
  instance_types  = var.node_instance_types

  scaling_config {
    desired_size = var.node_desired_size
    min_size     = var.node_min_size
    max_size     = var.node_max_size
  }

  # Graceful update policy: nodes are drained before replacement
  # max_unavailable = 1 ensures rolling updates with minimal disruption
  update_config {
    max_unavailable = 1
  }

  # Use AL2023 (Amazon Linux 2023) for the latest security patches and features
  ami_type = "AL2023_x86_64_STANDARD"

  # Capacity type: ON_DEMAND for stability in production
  capacity_type = "ON_DEMAND"

  # Disk size in GB for node root volumes
  disk_size = 50

  labels = {
    Environment = var.environment
    NodeGroup   = "primary"
  }

  # Ensure IAM policies are attached before creating the node group
  depends_on = [
    aws_iam_role_policy_attachment.eks_worker_node_policy,
    aws_iam_role_policy_attachment.eks_cni_policy,
    aws_iam_role_policy_attachment.eks_ecr_read_only,
    aws_iam_role_policy_attachment.eks_ssm_managed_instance,
  ]

  tags = {
    Name        = "${var.cluster_name}-node-group"
    Environment = var.environment
  }

  lifecycle {
    # Prevent Terraform from reverting externally-triggered scaling changes
    ignore_changes = [scaling_config[0].desired_size]
  }
}

# ─────────────────────────────────────────────────────────────
# OIDC Provider for IRSA (IAM Roles for Service Accounts)
# Allows Kubernetes service accounts to assume IAM roles,
# enabling fine-grained, pod-level AWS permissions without
# sharing node-level credentials.
# ─────────────────────────────────────────────────────────────

# Fetch the TLS certificate from the OIDC issuer URL
# Required to establish trust between AWS IAM and the EKS OIDC provider
data "tls_certificate" "eks" {
  url = aws_eks_cluster.main.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks" {
  url = aws_eks_cluster.main.identity[0].oidc[0].issuer

  client_id_list = ["sts.amazonaws.com"]

  # SHA-1 thumbprint of the root CA certificate for the OIDC issuer
  thumbprint_list = [data.tls_certificate.eks.certificates[0].sha1_fingerprint]

  tags = {
    Name        = "${var.cluster_name}-oidc-provider"
    Environment = var.environment
  }
}

# ─────────────────────────────────────────────────────────────
# EKS Addons — CoreDNS, kube-proxy, EBS CSI Driver
# Managed addons are automatically updated by AWS and run on
# the managed node group. Using OVERWRITE resolve_conflicts
# ensures Terraform can reconcile drift.
# ─────────────────────────────────────────────────────────────

# CoreDNS — Cluster DNS for service discovery
# Provides DNS resolution for Kubernetes services and pods
resource "aws_eks_addon" "coredns" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "coredns"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  # CoreDNS requires nodes to be running before it can be scheduled
  depends_on = [aws_eks_node_group.main]

  tags = {
    Name        = "${var.cluster_name}-coredns"
    Environment = var.environment
  }
}

# kube-proxy — Network proxy running on each node
# Maintains network rules for Kubernetes service abstraction
resource "aws_eks_addon" "kube_proxy" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "kube-proxy"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  tags = {
    Name        = "${var.cluster_name}-kube-proxy"
    Environment = var.environment
  }
}

# VPC CNI — Amazon VPC Container Network Interface
# Assigns VPC IP addresses directly to pods for native VPC networking
resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "vpc-cni"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  tags = {
    Name        = "${var.cluster_name}-vpc-cni"
    Environment = var.environment
  }
}

# ─────────────────────────────────────────────────────────────
# EBS CSI Driver — Persistent volume support
# Enables dynamic provisioning of EBS volumes for StatefulSets.
# Uses IRSA for secure, pod-level IAM permissions.
# ─────────────────────────────────────────────────────────────

# IAM role for the EBS CSI driver using IRSA
resource "aws_iam_role" "ebs_csi_driver" {
  name = "${var.cluster_name}-ebs-csi-driver-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.eks.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${replace(aws_eks_cluster.main.identity[0].oidc[0].issuer, "https://", "")}:aud" = "sts.amazonaws.com"
            "${replace(aws_eks_cluster.main.identity[0].oidc[0].issuer, "https://", "")}:sub" = "system:serviceaccount:kube-system:ebs-csi-controller-sa"
          }
        }
      }
    ]
  })

  tags = {
    Name        = "${var.cluster_name}-ebs-csi-driver-role"
    Environment = var.environment
  }
}

# Attach the AWS-managed EBS CSI driver policy
resource "aws_iam_role_policy_attachment" "ebs_csi_driver" {
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
  role       = aws_iam_role.ebs_csi_driver.name
}

# EBS CSI Driver addon with IRSA service account role
resource "aws_eks_addon" "ebs_csi_driver" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "aws-ebs-csi-driver"
  service_account_role_arn    = aws_iam_role.ebs_csi_driver.arn
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [
    aws_eks_node_group.main,
    aws_iam_role_policy_attachment.ebs_csi_driver,
  ]

  tags = {
    Name        = "${var.cluster_name}-ebs-csi-driver"
    Environment = var.environment
  }
}
