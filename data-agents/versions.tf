terraform {
  # optional() object attributes with defaults need 1.3; preconditions need 1.2.
  required_version = ">= 1.3"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.68 adds aws_bedrockagentcore_agent_runtime's platform_version (V2).
      version = ">= 6.68"
    }
  }
}
