# ─────────────────────────────────────────────────────────────
# ECR Module — Container Registry
# Creates a private ECR repository with image scanning on push,
# lifecycle policies for image retention, KMS encryption,
# and immutable image tags for supply-chain security.
# ─────────────────────────────────────────────────────────────

# ─────────────────────────────────────────────────────────────
# ECR Repository
# Private repository for storing Docker images. Immutable tags
# prevent overwriting published images, ensuring reproducible
# deployments and protecting against supply-chain attacks.
# ─────────────────────────────────────────────────────────────
resource "aws_ecr_repository" "main" {
  name                 = var.repository_name
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  # Enable automatic vulnerability scanning on every image push
  # Findings are available in the ECR console and via API
  image_scanning_configuration {
    scan_on_push = true
  }

  # Encrypt images at rest using AES-256 (AWS-managed key)
  # For customer-managed KMS keys, change encryption_type to "KMS"
  # and provide a kms_key ARN
  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = {
    Name        = var.repository_name
    Environment = var.environment
  }
}

# ─────────────────────────────────────────────────────────────
# ECR Lifecycle Policy
# Automatically expires old untagged images to control storage
# costs and reduce clutter. Keeps the 10 most recent tagged
# images and removes untagged images older than 7 days.
# ─────────────────────────────────────────────────────────────
resource "aws_ecr_lifecycle_policy" "main" {
  repository = aws_ecr_repository.main.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Remove untagged images older than 7 days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 7
        }
        action = {
          type = "expire"
        }
      },
      {
        rulePriority = 2
        description  = "Keep only the 10 most recent tagged images"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = ["v", "release", "build"]
          countType     = "imageCountMoreThan"
          countNumber   = 10
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}

# ─────────────────────────────────────────────────────────────
# ECR Repository Policy
# Restricts access to the repository. Only principals within
# the same AWS account can pull, push, and manage images.
# This prevents accidental cross-account exposure.
# ─────────────────────────────────────────────────────────────
data "aws_caller_identity" "current" {}

resource "aws_ecr_repository_policy" "main" {
  repository = aws_ecr_repository.main.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowAccountAccess"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action = [
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage",
          "ecr:BatchCheckLayerAvailability",
          "ecr:PutImage",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:DescribeRepositories",
          "ecr:GetRepositoryPolicy",
          "ecr:ListImages",
          "ecr:DescribeImages"
        ]
      }
    ]
  })
}
