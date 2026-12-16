output "ecr_repository_url" {
  description = "ECR repository URL for demo-api container images."
  value       = aws_ecr_repository.demo_api.repository_url
}

output "api_endpoint" {
  description = "API Gateway HTTP API invoke URL (null during Stage 1 ECR-only apply)."
  value       = var.enable_runtime ? aws_apigatewayv2_stage.default[0].invoke_url : null
}

output "lambda_function_name" {
  description = "Demo API Lambda function name."
  value       = var.enable_runtime ? aws_lambda_function.demo_api[0].function_name : null
}

output "lambda_stable_version" {
  description = "Published numeric Lambda version for the stable image applied by Terraform."
  value       = var.enable_runtime ? aws_lambda_function.demo_api[0].version : null
}

output "lambda_live_alias_arn" {
  description = "ARN of the weighted Lambda 'live' alias."
  value       = var.enable_runtime ? aws_lambda_alias.live[0].arn : null
}

output "cognito_user_pool_id" {
  description = "Cognito User Pool ID for operator MFA login."
  value       = var.enable_runtime ? aws_cognito_user_pool.operators[0].id : null
}

output "cognito_client_id" {
  description = "Cognito public SPA client ID for the operator dashboard."
  value       = var.enable_runtime ? aws_cognito_user_pool_client.dashboard[0].id : null
}

output "dynamodb_lock_table_name" {
  description = "DynamoDB table enforcing bounded k6 concurrency and cooldown locks."
  value       = var.enable_runtime ? aws_dynamodb_table.load_lock[0].name : null
}

output "ecs_cluster_arn" {
  description = "ECS Fargate cluster ARN for bounded k6 tasks."
  value       = var.enable_runtime ? aws_ecs_cluster.k6[0].arn : null
}

output "ecs_task_definition_arn" {
  description = "ECS task definition ARN for bounded k6."
  value       = var.enable_runtime ? aws_ecs_task_definition.k6[0].arn : null
}

output "k6_subnet_ids" {
  description = "Public subnet IDs used transiently when launching the Fargate k6 task."
  value       = var.enable_runtime ? aws_subnet.k6_public[*].id : []
}

output "k6_security_group_id" {
  description = "Egress-only security group ID for the Fargate k6 task."
  value       = var.enable_runtime ? aws_security_group.k6_task[0].id : null
}
