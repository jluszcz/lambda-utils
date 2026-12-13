terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 is the floor for `data.aws_region.current.region`.
      version = ">= 6.0"
    }
  }
}
