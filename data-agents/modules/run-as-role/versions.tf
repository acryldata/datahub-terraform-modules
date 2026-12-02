terraform {
  # optional() object attributes with defaults need 1.3; terraform_data needs 1.4.
  required_version = ">= 1.4"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 is the provider major version this module is tested with.
      version = ">= 6.0"
    }
  }
}
