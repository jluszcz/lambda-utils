data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  region     = data.aws_region.current.region
  iam_suffix = var.regional ? ".${local.region}" : ""
  artifact   = "${var.name}.zip"

  secret_parameters = { for s in var.secrets : s => "/${var.name}/${s}" }

  # Decided from inputs alone, so the counts below are known at plan time.
  bedrock = var.bedrock || var.bedrock_model_id != null

  # insecure_value: a String parameter, and `value` would mark the model id,
  # and everything derived from it, sensitive in every plan.
  bedrock_model_id = var.bedrock_model_id != null ? var.bedrock_model_id : (
    var.bedrock ? data.aws_ssm_parameter.bedrock_model_id[0].insecure_value : null
  )

  # Inference profile ids carry a geography prefix (`us.`, `eu.`, ...) that the
  # underlying foundation model's id doesn't.
  bedrock_foundation_model = local.bedrock_model_id == null ? null : replace(local.bedrock_model_id, "/^(us-gov|us|eu|apac|jp|au|ca|global)\\./", "")

  environment = merge(
    var.environment,
    { for s, parameter in local.secret_parameters : "${s}_PARAMETER" => parameter },
    local.bedrock ? { BEDROCK_MODEL_ID = local.bedrock_model_id } : {},
  )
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
    for_each = length(local.environment) > 0 ? [local.environment] : []

    content {
      variables = environment.value
    }
  }

  logging_config {
    log_format = var.log_format
    # Only JSON logs can be filtered by level; Lambda rejects a level on Text.
    application_log_level = var.log_format == "JSON" ? var.application_log_level : null
    log_group             = aws_cloudwatch_log_group.this.name
  }

  lifecycle {
    # Code is deployed by GitHub Actions, not Terraform.
    ignore_changes = [s3_bucket, s3_key, s3_object_version]
  }

  # An invocation before the log group exists makes Lambda create it, with no
  # retention, and the log group's own create then fails.
  depends_on = [
    aws_cloudwatch_log_group.this,
    aws_iam_role_policy_attachment.basic_execution,
    aws_iam_role_policy_attachment.secrets,
    # A new shared model changes BEDROCK_MODEL_ID and this policy in one apply;
    # updating the policy first keeps the function from invoking a model IAM
    # doesn't allow yet.
    aws_iam_role_policy_attachment.bedrock,
  ]
}

# Secrets

# The value is write-only, so Terraform neither stores it in state nor notices
# when it is overwritten out of band. Recreating a parameter (renaming the
# function or the secret) resets it to the placeholder, which jluszcz_rust_utils'
# `ssm` reader refuses by its "UNSET:" prefix.
resource "aws_ssm_parameter" "secret" {
  for_each = local.secret_parameters

  name             = each.value
  description      = "Secret for Lambda ${var.name}. Managed out of band: aws ssm put-parameter --overwrite."
  type             = "SecureString"
  value_wo         = "UNSET: aws ssm put-parameter --overwrite --name ${each.value} --value ..."
  value_wo_version = 1
}

# No kms:Decrypt: the parameters use the AWS managed aws/ssm key, whose key
# policy already allows decryption through SSM by any principal in the account.
data "aws_iam_policy_document" "secrets" {
  count = length(var.secrets) > 0 ? 1 : 0

  statement {
    actions   = ["ssm:GetParameter"]
    resources = [for p in aws_ssm_parameter.secret : p.arn]
  }
}

resource "aws_iam_policy" "secrets" {
  count = length(var.secrets) > 0 ? 1 : 0

  name   = "${var.name}.secrets${local.iam_suffix}"
  policy = data.aws_iam_policy_document.secrets[0].json
}

resource "aws_iam_role_policy_attachment" "secrets" {
  count = length(var.secrets) > 0 ? 1 : 0

  role       = aws_iam_role.lambda.name
  policy_arn = aws_iam_policy.secrets[0].arn
}

# Bedrock

# Created by the AmazonWebServices repo, one per region; the name is also a
# contract with jluszcz_rust_utils' bedrock client.
data "aws_ssm_parameter" "bedrock_model_id" {
  count = var.bedrock && var.bedrock_model_id == null ? 1 : 0

  name = "/bedrock/model-id"
}

# Both ARNs are needed: the inference profile is what gets invoked, and it
# routes to the foundation model, in whichever region it picks — hence the
# wildcard region. The model id is also passed to the function as
# BEDROCK_MODEL_ID, so the code invokes exactly what this policy allows.
data "aws_iam_policy_document" "bedrock" {
  count = local.bedrock ? 1 : 0

  statement {
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [
      "arn:aws:bedrock:*::foundation-model/${local.bedrock_foundation_model}",
      "arn:aws:bedrock:*:*:inference-profile/${local.bedrock_model_id}",
    ]
  }
}

resource "aws_iam_policy" "bedrock" {
  count = local.bedrock ? 1 : 0

  name   = "${var.name}.bedrock${local.iam_suffix}"
  policy = data.aws_iam_policy_document.bedrock[0].json
}

resource "aws_iam_role_policy_attachment" "bedrock" {
  count = local.bedrock ? 1 : 0

  role       = aws_iam_role.lambda.name
  policy_arn = aws_iam_policy.bedrock[0].arn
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

  # GetFunction backs the `aws lambda wait function-updated-v2` in github-utils'
  # deploy-lambda.yml, and InvokeFunction its optional post-deploy smoke test.
  statement {
    actions   = ["lambda:UpdateFunctionCode", "lambda:GetFunction", "lambda:InvokeFunction"]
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
