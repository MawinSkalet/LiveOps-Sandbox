resource "aws_cloudwatch_log_group" "demo_api" {
  count = var.enable_runtime ? 1 : 0

  name              = "/aws/lambda/liveops-demo-api-${var.session_id}"
  retention_in_days = 7
  kms_key_id        = aws_kms_key.session.arn
}

resource "aws_cloudwatch_log_group" "apigw" {
  count = var.enable_runtime ? 1 : 0

  name              = "/aws/apigateway/liveops-http-${var.session_id}"
  retention_in_days = 7
  kms_key_id        = aws_kms_key.session.arn
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "demo_api_lambda" {
  count = var.enable_runtime ? 1 : 0

  name               = "liveops-demo-api-lambda-${var.session_id}"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "demo_api_lambda_logs" {
  count = var.enable_runtime ? 1 : 0

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.demo_api[0].arn}:*"]
  }

  statement {
    effect = "Allow"
    actions = [
      "xray:PutTraceSegments",
      "xray:PutTelemetryRecords",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "demo_api_lambda" {
  count = var.enable_runtime ? 1 : 0

  name   = "liveops-demo-api-logs-xray"
  role   = aws_iam_role.demo_api_lambda[0].id
  policy = data.aws_iam_policy_document.demo_api_lambda_logs[0].json
}

resource "aws_lambda_function" "demo_api" {
  count = var.enable_runtime ? 1 : 0

  function_name = "liveops-demo-api-${var.session_id}"
  role          = aws_iam_role.demo_api_lambda[0].arn
  package_type  = "Image"
  image_uri     = var.stable_image_uri
  architectures = ["x86_64"]
  publish       = true
  memory_size   = 256
  timeout       = 15

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      RUNTIME_ENV          = "aws-lambda"
      CORS_ALLOWED_ORIGIN  = var.cors_allowed_origin
      OPERATOR_TEST_HEADER = "X-LiveOps-Fault-Mode"
      OPERATOR_TEST_TOKEN  = var.operator_test_token
    }
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.demo_api[0].name
  }

  depends_on = [
    aws_cloudwatch_log_group.demo_api,
    aws_iam_role_policy.demo_api_lambda,
  ]
}

resource "aws_lambda_alias" "live" {
  count = var.enable_runtime ? 1 : 0

  name             = "live"
  description      = "Weighted release alias controlled by operator during canary and rollback"
  function_name    = aws_lambda_function.demo_api[0].function_name
  function_version = aws_lambda_function.demo_api[0].version

  # Never overwrite operator-managed traffic split weights or rollback pointer via Terraform.
  lifecycle {
    ignore_changes = [
      function_version,
      routing_config,
    ]
  }
}

resource "aws_apigatewayv2_api" "http_api" {
  count = var.enable_runtime ? 1 : 0

  name          = "liveops-http-api-${var.session_id}"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = [var.cors_allowed_origin]
    allow_methods = ["GET", "POST", "OPTIONS"]
    allow_headers = [
      "Content-Type",
      "Authorization",
      "X-Request-Id",
      "X-LiveOps-Fault-Mode",
      "X-LiveOps-Test-Token",
    ]
    expose_headers = [
      "X-Request-Id",
      "X-Release-Version",
      "X-Git-Commit",
      "X-Runtime-Env",
      "X-Executed-Version",
    ]
    max_age = 300
  }
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  count = var.enable_runtime ? 1 : 0

  api_id           = aws_apigatewayv2_api.http_api[0].id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  name             = "cognito-operator-jwt"

  jwt_configuration {
    audience = [aws_cognito_user_pool_client.dashboard[0].id]
    issuer   = "https://${aws_cognito_user_pool.operators[0].endpoint}"
  }
}

# Public integration strips operator fault headers so public visitors cannot trigger 500s.
resource "aws_apigatewayv2_integration" "public_checkout" {
  count = var.enable_runtime ? 1 : 0

  api_id                 = aws_apigatewayv2_api.http_api[0].id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_alias.live[0].arn
  payload_format_version = "2.0"

  request_parameters = {
    "remove:header.x-liveops-fault-mode" = ""
    "remove:header.x-liveops-test-token" = ""
  }
}

# Authenticated operator test integration forwards fault headers strictly behind Cognito JWT.
resource "aws_apigatewayv2_integration" "operator_test" {
  count = var.enable_runtime ? 1 : 0

  api_id                 = aws_apigatewayv2_api.http_api[0].id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_alias.live[0].arn
  payload_format_version = "2.0"
}

locals {
  public_routes = toset([
    "GET /healthz",
    "GET /readyz",
    "GET /version",
    "GET /product",
    "POST /checkout",
  ])
}

resource "aws_apigatewayv2_route" "public" {
  for_each = var.enable_runtime ? local.public_routes : toset([])

  api_id    = aws_apigatewayv2_api.http_api[0].id
  route_key = each.key
  target    = "integrations/${aws_apigatewayv2_integration.public_checkout[0].id}"
}

resource "aws_apigatewayv2_route" "operator_test" {
  count = var.enable_runtime ? 1 : 0

  api_id             = aws_apigatewayv2_api.http_api[0].id
  route_key          = "POST /test/checkout"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito[0].id
  target             = "integrations/${aws_apigatewayv2_integration.operator_test[0].id}"
}

resource "aws_apigatewayv2_stage" "default" {
  count = var.enable_runtime ? 1 : 0

  api_id      = aws_apigatewayv2_api.http_api[0].id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = 50
    throttling_rate_limit  = 25
  }

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.apigw[0].arn
    format = jsonencode({
      requestId    = "$context.requestId"
      httpMethod   = "$context.httpMethod"
      routeKey     = "$context.routeKey"
      status       = "$context.status"
      responseTime = "$context.responseLatency"
    })
  }
}

resource "aws_lambda_permission" "apigw_live" {
  count = var.enable_runtime ? 1 : 0

  statement_id  = "AllowExecutionFromAPIGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.demo_api[0].function_name
  qualifier     = aws_lambda_alias.live[0].name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api[0].execution_arn}/*/*"
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  count = var.enable_runtime ? 1 : 0

  alarm_name          = "liveops-${var.session_id}-lambda-errors"
  alarm_description   = "Detects Lambda runtime errors during canary or operator probe"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 60
  statistic           = "Sum"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    FunctionName = aws_lambda_function.demo_api[0].function_name
  }
}
