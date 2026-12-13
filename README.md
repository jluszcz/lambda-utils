# lambda-utils

A Terraform module for an AWS Lambda function deployed from GitHub Actions: the function, its execution role and log
group, an errors alarm, and a deploy role that only the repository's `main` branch can assume.

It pairs with two things outside this repo:

- [`github-utils`](https://github.com/jluszcz/github-utils)' `deploy-lambda.yml`, which uploads `<name>.zip` to the
  code bucket and assumes `<name>.github-deploy` (plus `.<region>` when `regional`). This module creates exactly those.
- The `AmazonWebServices` repo, which creates the per-region code bucket, the GitHub OIDC provider, and the `alarms`
  SNS topic in each region that hosts functions. Apply that first.

## Usage

```hcl
module "lambda" {
  source = "git::https://github.com/jluszcz/lambda-utils.git?ref=v1.2.0"

  name              = "my-function"
  description       = "What it does"
  github_repository = "jluszcz/my-function"
  timeout           = 30

  environment = {
    SOME_SETTING = var.some_setting
  }
}

# Function-specific permissions attach to the module's execution role.
resource "aws_iam_role_policy_attachment" "extra" {
  role       = module.lambda.role_name
  policy_arn = aws_iam_policy.extra.arn
}
```

### Secrets

Secrets never go in `environment`, which lands in plaintext in both the Lambda config and Terraform state. Name them in
`secrets` instead:

```hcl
  secrets = ["API_KEY"]
```

The module creates a SecureString parameter `/<name>/API_KEY` holding a placeholder, lets the execution role read it, and
sets `API_KEY_PARAMETER=/<name>/API_KEY` on the function. The value is write-only, so it is never stored in state and
Terraform never reverts it. Set the real value after the first apply, before the next invocation:

```sh
aws ssm put-parameter --overwrite --name /<name>/API_KEY --value "$API_KEY"
```

`jluszcz_rust_utils::ssm::secret("API_KEY")` reads it at runtime (or `API_KEY` itself, for a local run).

Triggers (schedules, S3 notifications, Alexa) stay with the caller: they differ per function and take
`module.lambda.function_name` or `module.lambda.function_arn`.

A function that calls Bedrock sets `bedrock = true`. The module reads the account's shared model, an inference profile
id in the `/bedrock/model-id` SSM parameter that the AmazonWebServices repo creates, grants that profile and its
foundation model, and sets `BEDROCK_MODEL_ID` on the function, so the model the code invokes and the one IAM allows
can't disagree. The parameter is read at plan time: after it changes, each caller picks up the new model on its next
apply. A function that needs a different model passes `bedrock_model_id` instead, which skips the parameter. A caller that already has its own `<name>.bedrock` policy must move it into the module rather
than let it be destroyed and recreated, since the two share an IAM name:

```hcl
moved {
  from = aws_iam_policy.bedrock
  to   = module.lambda.aws_iam_policy.bedrock[0]
}

moved {
  from = aws_iam_role_policy_attachment.bedrock
  to   = module.lambda.aws_iam_role_policy_attachment.bedrock[0]
}
```

Logs default to Lambda's JSON format (`log_format`), which pairs with `jluszcz_rust_utils::lambda::run`'s JSON output:
each line carries its level and the invocation's `requestId`. Lambda can drop JSON lines below `application_log_level`; the module
defaults it to `TRACE` so the code's own verbosity decides, where Lambda's default (`INFO`) would silently drop debug
output.

See `variables.tf` for every input and its default.

## Rolling back a deploy

Functions run `$LATEST`; there are no published versions or aliases to flip. The code bucket is versioned, though,
so every artifact deployed in the last 30 days (its noncurrent-version expiry in AmazonWebServices) is still
there. To roll back, point the function at an earlier object version:

```sh
aws s3api list-object-versions --bucket <code-bucket> --prefix <name>.zip \
  --query 'Versions[].[VersionId,LastModified]' --output text
aws lambda update-function-code --function-name <name> \
  --s3-bucket <code-bucket> --s3-key <name>.zip --s3-object-version <version-id>
```

The next push to `main` redeploys over it.

## Versioning

Callers pin an immutable tag (`?ref=v1.2.3`); Dependabot's `terraform` ecosystem opens the bump PRs. Unlike
`github-utils`' moving `v2`, a change here only takes effect at the next `terraform apply` in each caller, so an explicit
bump costs nothing extra and makes that plan's diff attributable to the release.

## Development

```sh
terraform init -backend=false
terraform test                  # mocked provider; no AWS credentials
pre-commit run --all-files
```
