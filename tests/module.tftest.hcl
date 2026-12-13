mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "us-east-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{}"
    }
  }

  mock_data "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  mock_data "aws_sns_topic" {
    defaults = {
      arn = "arn:aws:sns:us-east-2:123456789012:alarms"
    }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      arn = "arn:aws:lambda:us-east-2:123456789012:function:app"
    }
  }
}

variables {
  name              = "app"
  description       = "An app"
  github_repository = "owner/app"
  timeout           = 10
}

run "names_follow_the_deploy_workflow_convention" {
  command = plan

  assert {
    condition     = aws_iam_role.lambda.name == "app.lambda"
    error_message = "execution role name"
  }

  assert {
    condition     = aws_iam_role.github_deploy.name == "app.github-deploy"
    error_message = "deploy role must be <project>.github-deploy, as deploy-lambda.yml assumes"
  }

  assert {
    condition     = aws_lambda_function.this.s3_key == "app.zip"
    error_message = "artifact must be <project>.zip, as deploy-lambda.yml uploads"
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.name == "/aws/lambda/app"
    error_message = "log group must be the one Lambda writes to by default"
  }
}

run "regional_suffixes_iam_names" {
  command = plan

  variables {
    regional = true
  }

  assert {
    condition     = aws_iam_role.lambda.name == "app.lambda.us-east-2"
    error_message = "execution role name"
  }

  assert {
    condition     = aws_iam_role.github_deploy.name == "app.github-deploy.us-east-2"
    error_message = "deploy role name"
  }

  assert {
    condition     = aws_iam_policy.github_deploy.name == "app.github-deploy.us-east-2"
    error_message = "deploy policy name"
  }
}

run "deploy_role_trusts_only_the_deploy_branch" {
  command = plan

  assert {
    condition = (
      jsondecode(aws_iam_role.github_deploy.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"]
      == "repo:owner/app:ref:refs/heads/main"
    )
    error_message = "deploy role must trust only refs/heads/main"
  }

  assert {
    condition     = !can(jsondecode(aws_iam_role.github_deploy.assume_role_policy).Statement[0].Condition.StringLike)
    error_message = "no wildcard subject match"
  }
}

run "alarm_notifies_the_topic" {
  command = plan

  assert {
    condition     = aws_cloudwatch_metric_alarm.errors[0].alarm_actions == toset(["arn:aws:sns:us-east-2:123456789012:alarms"])
    error_message = "alarm must notify the alarms topic"
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.errors[0].dimensions.FunctionName == "app"
    error_message = "alarm must watch this function"
  }
}

run "null_topic_disables_the_alarm" {
  command = plan

  variables {
    alarm_topic_name = null
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.errors) == 0
    error_message = "no alarm without a topic"
  }
}

run "empty_environment_emits_no_block" {
  command = plan

  assert {
    condition     = length(aws_lambda_function.this.environment) == 0
    error_message = "an empty environment block would show as a diff on functions without one"
  }
}

run "environment_is_passed_through" {
  command = plan

  variables {
    environment = { KEY = "value" }
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables["KEY"] == "value"
    error_message = "environment variables"
  }
}

run "rejects_a_malformed_repository" {
  command = plan

  variables {
    github_repository = "app"
  }

  expect_failures = [var.github_repository]
}

run "no_secrets_creates_no_parameters_or_policy" {
  command = plan

  assert {
    condition     = length(aws_ssm_parameter.secret) == 0 && length(aws_iam_policy.secrets) == 0
    error_message = "secrets resources must be absent unless asked for"
  }
}

run "secrets_become_parameters_named_in_the_environment" {
  command = plan

  variables {
    environment = { KEY = "value" }
    secrets     = ["API_KEY"]
  }

  assert {
    condition     = aws_ssm_parameter.secret["API_KEY"].name == "/app/API_KEY"
    error_message = "parameter must be /<name>/<SECRET>"
  }

  assert {
    condition     = aws_ssm_parameter.secret["API_KEY"].type == "SecureString"
    error_message = "secret must be a SecureString"
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables["API_KEY_PARAMETER"] == "/app/API_KEY"
    error_message = "function must be told the parameter name"
  }

  assert {
    condition     = !contains(keys(aws_lambda_function.this.environment[0].variables), "API_KEY")
    error_message = "the secret itself must not be in the environment"
  }

  assert {
    condition     = aws_lambda_function.this.environment[0].variables["KEY"] == "value"
    error_message = "plain environment variables are kept alongside"
  }

  assert {
    condition     = aws_iam_policy.secrets[0].name == "app.secrets"
    error_message = "secrets policy name"
  }
}

run "rejects_a_secret_also_passed_as_plain_environment" {
  command = plan

  variables {
    environment = { API_KEY = "plaintext" }
    secrets     = ["API_KEY"]
  }

  expect_failures = [var.secrets]
}

run "rejects_a_malformed_secret_name" {
  command = plan

  variables {
    secrets = ["api-key"]
  }

  expect_failures = [var.secrets]
}

run "rejects_an_environment_key_the_module_sets_for_a_secret" {
  command = plan

  variables {
    environment = { API_KEY_PARAMETER = "/elsewhere" }
    secrets     = ["API_KEY"]
  }

  expect_failures = [var.secrets]
}

run "rejects_a_secret_named_like_another_secrets_parameter_variable" {
  command = plan

  variables {
    secrets = ["API_KEY", "API_KEY_PARAMETER"]
  }

  expect_failures = [var.secrets]
}

run "rejects_secrets_for_a_function_named_like_a_reserved_ssm_prefix" {
  command = plan

  variables {
    name    = "ssm-cleaner"
    secrets = ["API_KEY"]
  }

  expect_failures = [var.secrets]
}
