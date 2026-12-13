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
