# Plan-time checks with a mocked AWS provider: no AWS access needed.
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  override_data {
    target = data.aws_caller_identity.current
    values = { account_id = "123456789012" }
  }
  override_data {
    target = data.aws_region.current
    values = { region = "us-west-2" }
  }
  override_data {
    target = data.aws_partition.current
    values = { partition = "aws" }
  }
}

variables {
  datahub_manager_role_arn = "arn:aws:iam::210987654321:role/data-agents-manager"
  external_id              = "test-external-id"
  tenant_id                = "test-tenant"
}

run "without_runtime" {
  command = plan

  assert {
    condition = (
      length(aws_bedrockagentcore_agent_runtime.universal) == 0 &&
      length(aws_bedrockagentcore_agent_runtime_endpoint.stable) == 0 &&
      length(aws_bedrockagentcore_agent_runtime_endpoint.previous) == 0 &&
      length(aws_bedrockagentcore_resource_policy.invoke) == 0 &&
      length(aws_iam_role.universal_exec) == 0 &&
      length(aws_iam_policy.agent_exec_boundary) == 0
    )
    error_message = "Without base_image_uri, no runtime, endpoints, invoke policies or execution role should be planned."
  }
  assert {
    condition     = output.runtime_arn == null && output.stable_endpoint_arn == null && output.previous_endpoint_arn == null && output.universal_exec_role_arn == null
    error_message = "Without base_image_uri, the runtime outputs should be null."
  }
  assert {
    condition     = output.foundation_version == "4" && aws_iam_role.deployer.tags["dpa:foundation-version"] == "4"
    error_message = "The deployer role should carry the foundation version."
  }
}

run "with_runtime" {
  command = plan

  variables {
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  assert {
    condition     = aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_name == "dpa_universal" && length(aws_bedrockagentcore_resource_policy.invoke) == 3
    error_message = "With base_image_uri, the runtime and its three invoke policies should be planned."
  }
  assert {
    condition     = output.universal_exec_role_arn == "arn:aws:iam::123456789012:role/dpa/us-west-2/dpa-us-west-2-universal-exec"
    error_message = "universal_exec_role_arn should be the execution role's ARN."
  }
  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.universal_exec[0].policy).Statement : s.Resource if s.Sid == "PullBaseImage"] == ["arn:aws:ecr:us-west-2:795586375822:repository/data-agents/universal"]
    error_message = "The execution role should pull only DataHub's data-agents/universal repository."
  }
  assert {
    condition     = toset(flatten([for s in jsondecode(aws_iam_role.deployer.assume_role_policy).Statement : [s.Condition.StringEquals["sts:ExternalId"]] if try(s.Condition.StringEquals["sts:ExternalId"], null) != null])) == toset(["test-external-id"])
    error_message = "The deployer trust should require the external ID."
  }
  assert {
    condition     = aws_bedrockagentcore_agent_runtime.universal[0].environment_variables == null
    error_message = "By default (catalog_trust prod) the runtime should set no environment variables."
  }
}

run "staging_catalog_trust" {
  command = plan

  variables {
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
    catalog_trust  = "staging"
  }

  assert {
    condition     = aws_bedrockagentcore_agent_runtime.universal[0].environment_variables == tomap({ UNIVERSAL_AGENT_CATALOG_TRUST = "staging" })
    error_message = "catalog_trust staging should set UNIVERSAL_AGENT_CATALOG_TRUST=staging on the runtime."
  }
}

run "unknown_catalog_trust_is_rejected" {
  command = plan

  variables {
    catalog_trust = "dev"
  }

  expect_failures = [var.catalog_trust]
}

run "boundary_matches_execution_role" {
  command = plan

  variables {
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  # Every action the execution role is allowed is also inside the boundary, and the
  # boundary allows nothing the role doesn't use. Resources aren't compared: each
  # boundary statement must cover the same or wider resources (checked in review).
  assert {
    condition = (
      toset(flatten([for s in jsondecode(aws_iam_role_policy.universal_exec[0].policy).Statement : s.Action])) ==
      toset(flatten([for s in jsondecode(aws_iam_policy.agent_exec_boundary[0].policy).Statement : s.Action]))
    )
    error_message = "The boundary's actions should be exactly the execution role's."
  }
}

run "vpc_is_rejected" {
  command = plan

  variables {
    network_mode = "VPC"
    vpc_config   = { subnet_ids = ["subnet-1"], security_group_ids = ["sg-1"] }
  }

  expect_failures = [terraform_data.checks]
}

run "bad_tag_is_rejected" {
  command = plan

  variables {
    tags = { Description = "runtime, deployer" }
  }

  expect_failures = [var.tags]
}

run "image_from_another_registry_is_rejected" {
  command = plan

  variables {
    base_image_uri = "111111111111.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  expect_failures = [aws_bedrockagentcore_agent_runtime.universal]
}

run "image_from_another_region_is_rejected" {
  command = plan

  variables {
    base_image_uri = "795586375822.dkr.ecr.us-east-1.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  expect_failures = [aws_bedrockagentcore_agent_runtime.universal]
}
