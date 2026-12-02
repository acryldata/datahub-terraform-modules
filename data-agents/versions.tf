terraform {
  # terraform_data needs 1.4; optional() object attributes with defaults need 1.3.
  required_version = ">= 1.4"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.68 adds aws_bedrockagentcore_agent_runtime's platform_version (V2).
      version = ">= 6.68"
    }
  }
}
