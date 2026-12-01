terraform {
  # optional() object attributes with defaults need 1.3; preconditions need 1.2.
  required_version = ">= 1.3"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.0 adds the per-resource `region` argument used by var.region.
      version = ">= 6.0"
    }
  }
}
