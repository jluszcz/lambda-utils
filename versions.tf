terraform {
  # 1.11 is the floor for write-only arguments (aws_ssm_parameter's `value_wo`).
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 is the floor for `data.aws_region.current.region`.
      version = ">= 6.0"
    }
  }
}
