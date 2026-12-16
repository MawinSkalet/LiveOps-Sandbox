resource "aws_cognito_user_pool" "operators" {
  count = var.enable_runtime ? 1 : 0

  name                     = "liveops-operators-${var.session_id}"
  mfa_configuration        = "ON"
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  software_token_mfa_configuration {
    enabled = true
  }

  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 1
  }
}

resource "aws_cognito_user_group" "operators" {
  count = var.enable_runtime ? 1 : 0

  name         = "operators"
  user_pool_id = aws_cognito_user_pool.operators[0].id
  description  = "Authorized LiveOps operators allowed to shift traffic and launch bounded load tests"
}

resource "aws_cognito_user_pool_client" "dashboard" {
  count = var.enable_runtime ? 1 : 0

  name            = "liveops-dashboard-${var.session_id}"
  user_pool_id    = aws_cognito_user_pool.operators[0].id
  generate_secret = false

  explicit_auth_flows = [
    "ALLOW_USER_SRP_AUTH",
    "ALLOW_ADMIN_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
  ]
}

resource "aws_dynamodb_table" "load_lock" {
  count = var.enable_runtime ? 1 : 0

  name           = "liveops-load-lock-${var.session_id}"
  billing_mode   = "PROVISIONED"
  read_capacity  = 5
  write_capacity = 5
  hash_key       = "pk"

  attribute {
    name = "pk"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.session.arn
  }

  point_in_time_recovery {
    enabled = true
  }
}

# Minimal public-only VPC for the short-lived Fargate k6 task (avoids NAT Gateway cost).
resource "aws_vpc" "k6" {
  count = var.enable_runtime ? 1 : 0

  cidr_block           = "10.70.0.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "liveops-k6-vpc-${var.session_id}"
  }
}

resource "aws_default_security_group" "k6_default" {
  count = var.enable_runtime ? 1 : 0

  vpc_id = aws_vpc.k6[0].id
}

resource "aws_internet_gateway" "k6" {
  count = var.enable_runtime ? 1 : 0

  vpc_id = aws_vpc.k6[0].id

  tags = {
    Name = "liveops-k6-igw-${var.session_id}"
  }
}

resource "aws_subnet" "k6_public" {
  count = var.enable_runtime ? 2 : 0

  vpc_id                  = aws_vpc.k6[0].id
  cidr_block              = cidrsubnet(aws_vpc.k6[0].cidr_block, 2, count.index)
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = false

  tags = {
    Name = "liveops-k6-public-${count.index}-${var.session_id}"
  }
}

resource "aws_route_table" "k6_public" {
  count = var.enable_runtime ? 1 : 0

  vpc_id = aws_vpc.k6[0].id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.k6[0].id
  }

  tags = {
    Name = "liveops-k6-rt-${var.session_id}"
  }
}

resource "aws_route_table_association" "k6_public" {
  count = var.enable_runtime ? 2 : 0

  subnet_id      = aws_subnet.k6_public[count.index].id
  route_table_id = aws_route_table.k6_public[0].id
}

resource "aws_security_group" "k6_task" {
  count = var.enable_runtime ? 1 : 0

  name        = "liveops-k6-task-${var.session_id}"
  description = "Egress-only HTTPS security group for ephemeral Fargate k6 load generator"
  vpc_id      = aws_vpc.k6[0].id

  #trivy:ignore:AVD-AWS-0104 Ephemeral Fargate k6 task requires outbound HTTPS 443 to public API Gateway and container image pull without a NAT Gateway.
  egress {
    description = "Outbound HTTPS 443 to API Gateway and image registries"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_ecs_cluster" "k6" {
  count = var.enable_runtime ? 1 : 0

  name = "liveops-k6-${var.session_id}"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

resource "aws_cloudwatch_log_group" "k6" {
  count = var.enable_runtime ? 1 : 0

  name              = "/ecs/liveops-k6-${var.session_id}"
  retention_in_days = 7
  kms_key_id        = aws_kms_key.session.arn
}

data "aws_iam_policy_document" "ecs_task_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "k6_execution" {
  count = var.enable_runtime ? 1 : 0

  name               = "liveops-k6-exec-${var.session_id}"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
}

data "aws_iam_policy_document" "k6_execution_policy" {
  count = var.enable_runtime ? 1 : 0

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.k6[0].arn}:*"]
  }
}

resource "aws_iam_role_policy" "k6_execution" {
  count = var.enable_runtime ? 1 : 0

  name   = "liveops-k6-exec-logs"
  role   = aws_iam_role.k6_execution[0].id
  policy = data.aws_iam_policy_document.k6_execution_policy[0].json
}

resource "aws_iam_role" "k6_task" {
  count = var.enable_runtime ? 1 : 0

  name               = "liveops-k6-task-${var.session_id}"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
}

resource "aws_ecs_task_definition" "k6" {
  count = var.enable_runtime ? 1 : 0

  family                   = "liveops-k6-${var.session_id}"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.k6_execution[0].arn
  task_role_arn            = aws_iam_role.k6_task[0].arn

  container_definitions = jsonencode([
    {
      name                   = "k6"
      image                  = "grafana/k6:latest"
      essential              = true
      readonlyRootFilesystem = true
      command                = ["version"]
      environment = [
        { name = "K6_RPS", value = tostring(var.k6_rps) },
        { name = "K6_DURATION_SEC", value = tostring(var.k6_duration_sec) },
        { name = "K6_MAX_VUS", value = tostring(var.k6_max_vus) },
        { name = "K6_WATCHDOG_SEC", value = "180" },
        { name = "TARGET_BASE_URL", value = aws_apigatewayv2_stage.default[0].invoke_url },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.k6[0].name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "k6"
        }
      }
    }
  ])
}
