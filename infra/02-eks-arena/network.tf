data "aws_caller_identity" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

# Minimal 2-AZ public VPC for ephemeral EKS nodes without NAT Gateway overhead.
resource "aws_vpc" "arena" {
  cidr_block           = "10.72.0.0/22"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "liveops-eks-vpc-${var.session_id}"
  }
}

resource "aws_default_security_group" "arena_default" {
  vpc_id = aws_vpc.arena.id
}

resource "aws_internet_gateway" "arena" {
  vpc_id = aws_vpc.arena.id

  tags = {
    Name = "liveops-eks-igw-${var.session_id}"
  }
}

resource "aws_subnet" "arena_public" {
  count = 2

  vpc_id                  = aws_vpc.arena.id
  cidr_block              = cidrsubnet(aws_vpc.arena.cidr_block, 2, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = false

  tags = {
    Name                                                  = "liveops-eks-public-${count.index}-${var.session_id}"
    "kubernetes.io/cluster/liveops-eks-${var.session_id}" = "shared"
    "kubernetes.io/role/elb"                              = "1"
  }
}

resource "aws_route_table" "arena_public" {
  vpc_id = aws_vpc.arena.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.arena.id
  }

  tags = {
    Name = "liveops-eks-rt-${var.session_id}"
  }
}

resource "aws_route_table_association" "arena_public" {
  count = 2

  subnet_id      = aws_subnet.arena_public[count.index].id
  route_table_id = aws_route_table.arena_public.id
}
