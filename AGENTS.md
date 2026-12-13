# AGENTS.md

A Terraform module shared by the Lambda repos (JakeSky-rs, ListOfLists-rs, LogStreamGC, mbtalerts). See `README.md` for
usage and versioning.

## Changing a resource name or address breaks callers

Every caller adopted this module over resources that already existed, using `moved` blocks from its old addresses to
`module.lambda.<address>`. So:

- Renaming a resource here (`aws_lambda_function.this` → anything) makes every caller plan a destroy and recreate on
  its next bump, unless this module ships a `moved` block for it.
- Any change to a computed name (`<name>.lambda`, `<name>.github-deploy`, the `.<region>` suffix, `<name>.zip`) renames
  live IAM roles and breaks `github-utils`' `deploy-lambda.yml`, which derives the same names from `project`. Change
  both together or neither.

## The deploy role's trust

The `sub` condition assumes GitHub's default OIDC subject format (`repo:<owner>/<repo>:ref:refs/heads/<branch>`). A repo
that customizes its subject claim, or a deploy job that sets `environment:` (which changes `sub` to
`repo:...:environment:<name>`), can no longer assume the role. Check
`gh api repos/<owner>/<repo>/actions/oidc/customization/sub` before relying on it for a new caller.

## Secrets' placeholder is a contract with rust-utils

`aws_ssm_parameter.secret` writes a placeholder starting with `UNSET:`, and `jluszcz_rust_utils::ssm` refuses any value
with that prefix, so a parameter that was recreated (and so reset) fails at cold start naming the parameter, rather than
sending the placeholder to an API as a credential. Change the prefix in both or neither. Bumping `value_wo_version`
rewrites the placeholder over every caller's real value on their next apply; don't.

## Releasing

Tag the merged `main` with the next semver (`git tag -a v1.1.0 -m "..." origin/main && git push origin v1.1.0`); never
move a tag. A change that would make an existing caller's plan replace or rename something is a major bump.
