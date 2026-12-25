provider "aws" {
  region = "us-west-2"
}

# Copy these values from the account linking page in DataHub.
# The ones below are placeholders.
locals {
  datahub = {
    manager_role_arn = "arn:aws:iam::123456789012:role/replace-with-datahub-manager-role"
    external_id      = "replace-with-external-id"
    tenant_id        = "your-company"
    base_image_uri   = "123456789012.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }
}

module "data_agents" {
  source = "../"

  datahub_manager_role_arn = local.datahub.manager_role_arn
  external_id              = local.datahub.external_id
  tenant_id                = local.datahub.tenant_id
  base_image_uri           = local.datahub.base_image_uri

  # Optional: a sandbox where agents run code, with no AWS role and no network.
  # It adds a locked VPC and one AgentCore Code Interpreter. See the README.
  # enable_sandbox = true

  tags = {
    owner = "data-platform"
  }
}

# Optional: an AWS identity for one agent. Only that agent's runs can assume it.
module "run_as_s3_reader" {
  source = "../modules/run-as-role"

  agent_key               = "s3-reader"
  universal_exec_role_arn = module.data_agents.universal_exec_role_arn
  inline_policies = {
    s3-reader = data.aws_iam_policy_document.s3_reader.json
  }
}

data "aws_iam_policy_document" "s3_reader" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::<your-bucket>"]
  }

  statement {
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::<your-bucket>/*"]
  }
}
