# ─────────────────────────────────────────────────────────────
# VPC Module Outputs
# ─────────────────────────────────────────────────────────────

output "vpc_id" {
  description = "The ID of the VPC. Used by downstream modules (EKS, RDS, etc.) to place resources into this network."
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "List of public subnet IDs across 3 AZs. Used for internet-facing load balancers and NAT Gateways."
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "List of private subnet IDs across 3 AZs. Used for EKS worker nodes, databases, and backend services."
  value       = aws_subnet.private[*].id
}

output "nat_gateway_ip" {
  description = "The Elastic IP address of the NAT Gateway. Useful for allowlisting outbound traffic from private subnets."
  value       = aws_eip.nat.public_ip
}

output "vpc_cidr_block" {
  description = "The CIDR block of the VPC. Useful for configuring security group rules and network policies."
  value       = aws_vpc.main.cidr_block
}
