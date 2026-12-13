output "function_name" {
  value = aws_lambda_function.this.function_name
}

output "function_arn" {
  value = aws_lambda_function.this.arn
}

output "role_name" {
  description = "Execution role name, for attaching the function's own policies."
  value       = aws_iam_role.lambda.name
}

output "role_arn" {
  value = aws_iam_role.lambda.arn
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.this.name
}

output "github_deploy_role_arn" {
  value = aws_iam_role.github_deploy.arn
}
