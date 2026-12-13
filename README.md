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
  source = "git::https://github.com/jluszcz/lambda-utils.git?ref=v1.0.0"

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

See `variables.tf` for every input and its default.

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
