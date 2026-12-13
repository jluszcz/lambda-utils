data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  region     = data.aws_region.current.region
  iam_suffix = var.regional ? ".${local.region}" : ""
  artifact   = "${var.name}.zip"
}

# Created by the AmazonWebServices repo, one per region.
data "aws_s3_bucket" "code" {
  bucket = format("code-%s-%s-an", data.aws_caller_identity.current.account_id, local.region)
}

# Execution role

data "aws_iam_policy_document" "assume_role" {
  statement {
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${var.name}.lambda${local.iam_suffix}"
  assume_role_policy = data.aws_iam_policy_document.assume_role.json
}

resource "aws_iam_role_policy_attachment" "basic_execution" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Function

resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "this" {
  function_name = var.name
  description   = var.description
  s3_bucket     = data.aws_s3_bucket.code.bucket
  s3_key        = local.artifact
  role          = aws_iam_role.lambda.arn
  architectures = var.architectures
  runtime       = var.runtime
  handler       = var.handler
  publish       = false
  timeout       = var.timeout
  memory_size   = var.memory_size

  dynamic "environment" {
    for_each = length(var.environment) > 0 ? [var.environment] : []

    content {
      variables = environment.value
    }
  }

  lifecycle {
    # Code is deployed by GitHub Actions, not Terraform.
    ignore_changes = [s3_bucket, s3_key, s3_object_version]
  }

  # An invocation before the log group exists makes Lambda create it, with no
  # retention, and the log group's own create then fails.
  depends_on = [aws_cloudwatch_log_group.this, aws_iam_role_policy_attachment.basic_execution]
}

# Errors alarm

data "aws_sns_topic" "alarms" {
  count = var.alarm_topic_name == null ? 0 : 1

  name = var.alarm_topic_name
}

# Errors counts both unhandled errors and timeouts. Scheduled and S3-triggered
# functions have no caller to notice a failure, so this is the only signal.
resource "aws_cloudwatch_metric_alarm" "errors" {
  count = var.alarm_topic_name == null ? 0 : 1

  alarm_name        = "${var.name}-errors"
  alarm_description = "Lambda ${var.name} failed or timed out. Logs: ${aws_cloudwatch_log_group.this.name}"

  namespace   = "AWS/Lambda"
  metric_name = "Errors"
  dimensions = {
    FunctionName = aws_lambda_function.this.function_name
  }

  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  # No invocations means no datapoints, which for a daily job is most of the time.
  treat_missing_data = "notBreaching"

  # No ok_actions: recovery is the next quiet period, so it would just double the mail.
  alarm_actions = [data.aws_sns_topic.alarms[0].arn]
}

# GitHub Actions deploy role

# Created by the AmazonWebServices repo.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

data "aws_iam_policy_document" "github_deploy" {
  statement {
    # GetObject too: update-function-code makes Lambda fetch the artifact with
    # the caller's credentials, not the function's execution role.
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${data.aws_s3_bucket.code.arn}/${local.artifact}"]
  }

  # GetFunction backs the `aws lambda wait function-updated-v2` in github-utils' deploy-lambda.yml.
  statement {
    actions   = ["lambda:UpdateFunctionCode", "lambda:GetFunction"]
    resources = [aws_lambda_function.this.arn]
  }
}

resource "aws_iam_policy" "github_deploy" {
  name   = "${var.name}.github-deploy${local.iam_suffix}"
  policy = data.aws_iam_policy_document.github_deploy.json
}

resource "aws_iam_role" "github_deploy" {
  name = "${var.name}.github-deploy${local.iam_suffix}"

  # `sub` is pinned to one branch, not `repo:<repo>:*`: any branch's workflow
  # (Dependabot's, a PR branch's) could otherwise ship code to the function.
  # This is GitHub's default `sub` format; a repo with a customized OIDC
  # subject claim needs a different value here.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = data.aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "repo:${var.github_repository}:ref:refs/heads/${var.deploy_branch}"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "github_deploy" {
  role       = aws_iam_role.github_deploy.name
  policy_arn = aws_iam_policy.github_deploy.arn
}
