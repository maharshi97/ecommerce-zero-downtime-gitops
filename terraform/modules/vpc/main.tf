# ─────────────────────────────────────────────────────────────
# VPC Module — Network Foundation
# Creates a production-grade VPC with public and private subnets
# across 3 Availability Zones, Internet Gateway, NAT Gateway,
# and route tables with EKS-compatible tagging.
# ─────────────────────────────────────────────────────────────

# Retrieve the list of AZs available in the configured region.
# This ensures the module works in any region without hardcoding AZ names.
data "aws_availability_zones" "available" {
  state = "available"

  # Exclude Local Zones and Wavelength Zones which may not support all services
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

# ─────────────────────────────────────────────────────────────
# VPC — The core network boundary
# DNS support and DNS hostnames are required for EKS and for
# private hosted zones used by internal service discovery.
# ─────────────────────────────────────────────────────────────
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name                                        = "${var.cluster_name}-vpc"
    Environment                                 = var.environment
    "kubernetes.io/cluster/${var.cluster_name}"  = "shared"
  }
}

# ─────────────────────────────────────────────────────────────
# Internet Gateway — Provides internet access for public subnets
# Required for ALB/NLB ingress and NAT Gateway outbound traffic
# ─────────────────────────────────────────────────────────────
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name        = "${var.cluster_name}-igw"
    Environment = var.environment
  }
}

# ─────────────────────────────────────────────────────────────
# Public Subnets — 3 subnets, one per AZ
# Used for load balancers, NAT Gateway, and bastion hosts.
# The kubernetes.io/role/elb tag tells the AWS Load Balancer
# Controller to place internet-facing ALBs/NLBs here.
# ─────────────────────────────────────────────────────────────
resource "aws_subnet" "public" {
  count = 3

  vpc_id                  = aws_vpc.main.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 4, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name                                        = "${var.cluster_name}-public-${data.aws_availability_zones.available.names[count.index]}"
    Environment                                 = var.environment
    "kubernetes.io/cluster/${var.cluster_name}"  = "shared"
    "kubernetes.io/role/elb"                     = "1"
    Tier                                         = "public"
  }
}

# ─────────────────────────────────────────────────────────────
# Private Subnets — 3 subnets, one per AZ
# Used for EKS worker nodes, RDS, ElastiCache, and other
# backend services. The kubernetes.io/role/internal-elb tag
# tells the AWS LB Controller to place internal ALBs here.
# CIDR offsets start at 8 to avoid overlap with public subnets.
# ─────────────────────────────────────────────────────────────
resource "aws_subnet" "private" {
  count = 3

  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, count.index + 8)
  availability_zone = data.aws_availability_zones.available.names[count.index]

  tags = {
    Name                                        = "${var.cluster_name}-private-${data.aws_availability_zones.available.names[count.index]}"
    Environment                                 = var.environment
    "kubernetes.io/cluster/${var.cluster_name}"  = "shared"
    "kubernetes.io/role/internal-elb"            = "1"
    Tier                                         = "private"
  }
}

# ─────────────────────────────────────────────────────────────
# Elastic IP for NAT Gateway
# A static EIP ensures outbound traffic from private subnets
# always originates from a predictable IP (useful for allowlists).
# ─────────────────────────────────────────────────────────────
resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name        = "${var.cluster_name}-nat-eip"
    Environment = var.environment
  }

  # The EIP requires the IGW to exist before allocation in a VPC context
  depends_on = [aws_internet_gateway.main]
}

# ─────────────────────────────────────────────────────────────
# NAT Gateway — Single instance for cost optimization
# Placed in the first public subnet. All private subnets route
# outbound traffic through this gateway. For production HA,
# consider deploying one NAT Gateway per AZ.
# ─────────────────────────────────────────────────────────────
resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id

  tags = {
    Name        = "${var.cluster_name}-nat-gw"
    Environment = var.environment
  }

  depends_on = [aws_internet_gateway.main]
}

# ─────────────────────────────────────────────────────────────
# Public Route Table — Routes internet traffic via the IGW
# Associated with all three public subnets.
# ─────────────────────────────────────────────────────────────
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  # Default route sends all non-local traffic to the Internet Gateway
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name        = "${var.cluster_name}-public-rt"
    Environment = var.environment
  }
}

# Associate each public subnet with the public route table
resource "aws_route_table_association" "public" {
  count = 3

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ─────────────────────────────────────────────────────────────
# Private Route Table — Routes internet traffic via the NAT GW
# Associated with all three private subnets. This allows nodes
# in private subnets to pull container images and reach AWS APIs
# without exposing them directly to the internet.
# ─────────────────────────────────────────────────────────────
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  # Default route sends all non-local traffic through the NAT Gateway
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }

  tags = {
    Name        = "${var.cluster_name}-private-rt"
    Environment = var.environment
  }
}

# Associate each private subnet with the private route table
resource "aws_route_table_association" "private" {
  count = 3

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# ─────────────────────────────────────────────────────────────
# VPC Flow Logs — Network traffic auditing
# Captures accepted and rejected traffic metadata to CloudWatch
# for security monitoring, troubleshooting, and compliance.
# ─────────────────────────────────────────────────────────────
resource "aws_flow_log" "main" {
  vpc_id               = aws_vpc.main.id
  traffic_type         = "ALL"
  iam_role_arn         = aws_iam_role.flow_log.arn
  log_destination      = aws_cloudwatch_log_group.flow_log.arn
  log_destination_type = "cloud-watch-logs"
  max_aggregation_interval = 60

  tags = {
    Name        = "${var.cluster_name}-flow-log"
    Environment = var.environment
  }
}

# CloudWatch Log Group to store VPC flow logs with 30-day retention
resource "aws_cloudwatch_log_group" "flow_log" {
  name              = "/aws/vpc/flow-log/${var.cluster_name}"
  retention_in_days = 30

  tags = {
    Name        = "${var.cluster_name}-flow-log-group"
    Environment = var.environment
  }
}

# IAM Role that allows VPC Flow Logs to write to CloudWatch
resource "aws_iam_role" "flow_log" {
  name = "${var.cluster_name}-vpc-flow-log-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "vpc-flow-logs.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name        = "${var.cluster_name}-flow-log-role"
    Environment = var.environment
  }
}

# Policy granting the flow log role permission to create and write log streams
resource "aws_iam_role_policy" "flow_log" {
  name = "${var.cluster_name}-vpc-flow-log-policy"
  role = aws_iam_role.flow_log.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "logs:DescribeLogGroups",
          "logs:DescribeLogStreams"
        ]
        Effect   = "Allow"
        Resource = "*"
      }
    ]
  })
}
