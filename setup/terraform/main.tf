####################
# VPC Configuration
####################

resource "aws_vpc" "vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "udacity"
  }
}

########################
# Internet Gateway
########################

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.vpc.id

  tags = {
    Name = "udacity-igw"
  }
}

########################
# Public Subnet
########################

resource "aws_subnet" "public_subnet" {
  vpc_id                  = aws_vpc.vpc.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "us-east-1${var.public_az}"
  map_public_ip_on_launch = true

  tags = {
    Name = "udacity-public"
  }
}

########################
# Public Route Table
########################

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "public"
  }
}

########################
# Public Route Association
########################

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public_subnet.id
  route_table_id = aws_route_table.public.id
}

########################
# Private Subnet
########################

resource "aws_subnet" "private_subnet" {
  vpc_id            = aws_vpc.vpc.id
  availability_zone = "us-east-1${var.private_az}"
  cidr_block        = "10.0.2.0/24"

  tags = {
    Name = "udacity-private"
  }
}

########################
# Private Route Table
########################

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.vpc.id

  tags = {
    Name = "private"
  }
}

########################
# Private Route Association
########################

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private_subnet.id
  route_table_id = aws_route_table.private.id
}

########################
# VPC Endpoints
########################

# EKS VPC Endpoint
resource "aws_vpc_endpoint" "eks" {
  count = var.enable_private ? 1 : 0

  vpc_id            = aws_vpc.vpc.id
  service_name      = "com.amazonaws.us-east-1.eks"
  vpc_endpoint_type = "Interface"

  security_group_ids = [
    aws_eks_cluster.main.vpc_config[0].cluster_security_group_id
  ]

  subnet_ids = [
    aws_subnet.private_subnet.id
  ]

  private_dns_enabled = true
}

# EC2 VPC Endpoint
resource "aws_vpc_endpoint" "ec2" {
  count = var.enable_private ? 1 : 0

  vpc_id            = aws_vpc.vpc.id
  service_name      = "com.amazonaws.us-east-1.ec2"
  vpc_endpoint_type = "Interface"

  security_group_ids = [
    aws_eks_cluster.main.vpc_config[0].cluster_security_group_id
  ]

  subnet_ids = [
    aws_subnet.private_subnet.id
  ]

  private_dns_enabled = true
}

# ECR Docker VPC Endpoint
resource "aws_vpc_endpoint" "ecr_dkr_endpoint" {
  count = var.enable_private ? 1 : 0

  vpc_id            = aws_vpc.vpc.id
  service_name      = "com.amazonaws.us-east-1.ecr.dkr"
  vpc_endpoint_type = "Interface"

  security_group_ids = [
    aws_eks_cluster.main.vpc_config[0].cluster_security_group_id
  ]

  subnet_ids = [
    aws_subnet.private_subnet.id
  ]

  private_dns_enabled = true
}

# ECR API VPC Endpoint
resource "aws_vpc_endpoint" "ecr_api_endpoint" {
  count = var.enable_private ? 1 : 0

  vpc_id            = aws_vpc.vpc.id
  service_name      = "com.amazonaws.us-east-1.ecr.api"
  vpc_endpoint_type = "Interface"

  security_group_ids = [
    aws_eks_cluster.main.vpc_config[0].cluster_security_group_id
  ]

  subnet_ids = [
    aws_subnet.private_subnet.id
  ]

  private_dns_enabled = true
}

###################
# ECR Repositories
###################

resource "aws_ecr_repository" "frontend" {
  name                 = "frontend"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_repository" "backend" {
  name                 = "backend"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

################
# EKS Cluster
################

resource "aws_eks_cluster" "main" {
  name     = "cluster"
  version  = var.k8s_version
  role_arn = aws_iam_role.eks_cluster.arn

  vpc_config {
    subnet_ids = [
      aws_subnet.private_subnet.id,
      aws_subnet.public_subnet.id
    ]

    endpoint_public_access  = var.enable_private ? false : true
    endpoint_private_access = true
  }

  depends_on = [
    aws_iam_role_policy_attachment.eks_cluster,
    aws_iam_role_policy_attachment.eks_service
  ]
}

########################
# EKS Cluster IAM Role
########################

resource "aws_iam_role" "eks_cluster" {
  name = "eks_cluster_role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Action = "sts:AssumeRole"

        Principal = {
          Service = "eks.amazonaws.com"
        }
      }
    ]
  })
}

########################
# EKS Cluster Policy
########################

resource "aws_iam_role_policy_attachment" "eks_cluster" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

########################
# EKS Service Policy
########################

resource "aws_iam_role_policy_attachment" "eks_service" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSServicePolicy"
}

##################
# EKS Node Group
##################

resource "aws_eks_node_group" "main" {
  node_group_name = "udacity"

  cluster_name = aws_eks_cluster.main.name

  version = aws_eks_cluster.main.version

  node_role_arn = aws_iam_role.node_group.arn

  # IMPORTANT:
  # The Terraform AWS provider currently being used
  # does not support AL2023_x86_64_STANDARD.
  #
  # Use Amazon Linux 2 with this provider.
  ami_type = "AL2_x86_64"

  subnet_ids = [
    var.enable_private
    ? aws_subnet.private_subnet.id
    : aws_subnet.public_subnet.id
  ]

  instance_types = [
    "t3.small"
  ]

  capacity_type = "ON_DEMAND"

  disk_size = 20

  scaling_config {
    desired_size = 1
    min_size     = 1
    max_size     = 1
  }

  depends_on = [
    aws_iam_role_policy_attachment.node_group_policy,
    aws_iam_role_policy_attachment.cni_policy,
    aws_iam_role_policy_attachment.ecr_policy
  ]

  lifecycle {
    ignore_changes = [
      scaling_config[0].desired_size
    ]
  }
}

########################
# EKS Node IAM Role
########################

resource "aws_iam_role" "node_group" {
  name = "udacity-node-group"

  assume_role_policy = data.aws_iam_policy_document.assume_role_policy.json
}

########################
# EKS Worker Node Policy
########################

resource "aws_iam_role_policy_attachment" "node_group_policy" {
  role       = aws_iam_role.node_group.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

########################
# EKS CNI Policy
########################

resource "aws_iam_role_policy_attachment" "cni_policy" {
  role       = aws_iam_role.node_group.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

########################
# ECR Read Only Policy
########################

resource "aws_iam_role_policy_attachment" "ecr_policy" {
  role       = aws_iam_role.node_group.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

########################
# EC2 Assume Role Policy
########################

data "aws_iam_policy_document" "assume_role_policy" {
  statement {
    effect = "Allow"

    actions = [
      "sts:AssumeRole"
    ]

    principals {
      type = "Service"

      identifiers = [
        "ec2.amazonaws.com"
      ]
    }
  }
}

######################
# CodeBuild Resources
######################

resource "aws_codebuild_project" "codebuild" {
  name          = "udacity"
  description   = "Udacity CodeBuild project"
  service_role  = aws_iam_role.codebuild.arn
  build_timeout = 60

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    compute_type                = "BUILD_GENERAL1_SMALL"
    image                       = "aws/codebuild/standard:5.0"
    type                        = "LINUX_CONTAINER"
    image_pull_credentials_type = "CODEBUILD"
    privileged_mode             = true
  }

  source {
    type            = "GITHUB"
    location        = "https://github.com/Channa1915/Movie-Picture-Pipeline.git"
    git_clone_depth = 1
    buildspec       = "buildspec.yml"
  }

  cache {
    type = "NO_CACHE"
  }
}

########################
# CodeBuild IAM Role
########################

resource "aws_iam_role" "codebuild" {
  name = "codebuild-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Principal = {
          Service = "codebuild.amazonaws.com"
        }

        Action = "sts:AssumeRole"
      }
    ]
  })
}

########################
# CodeBuild Admin Access
########################

resource "aws_iam_role_policy_attachment" "codebuild" {
  role       = aws_iam_role.codebuild.name
  policy_arn = "arn:aws:iam::aws:policy/AWSCodeBuildAdminAccess"
}

########################
# GitHub Action User
########################

resource "aws_iam_user" "github_action_user" {
  name = "github-action-user"
}

############################################################
# GitHub Action User Policy
#
# Disabled because AWS Academy voclabs normally does not
# permit iam:PutUserPolicy.
############################################################

# resource "aws_iam_user_policy" "github_action_user_permission" {
#   user   = aws_iam_user.github_action_user.name
#   policy = data.aws_iam_policy_document.github_policy.json
# }

########################
# GitHub Policy Document
########################

data "aws_iam_policy_document" "github_policy" {
  statement {
    effect = "Allow"

    actions = [
      "ecr:*",
      "eks:*",
      "ec2:*",
      "iam:GetUser"
    ]

    resources = [
      "*"
    ]
  }
}