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
  assert {
    condition = (
      length(aws_vpc.sandbox) == 0 &&
      length(aws_subnet.sandbox) == 0 &&
      length(aws_default_route_table.sandbox) == 0 &&
      length(aws_default_security_group.sandbox) == 0 &&
      length(aws_security_group.sandbox) == 0 &&
      length(aws_bedrockagentcore_code_interpreter.sandbox) == 0
    )
    error_message = "By default no sandbox VPC, subnets, security groups or interpreter should be planned."
  }
  assert {
    condition     = output.sandbox_code_interpreter_id == null && output.sandbox_code_interpreter_arn == null && output.sandbox_vpc_id == null && output.sandbox_security_group_id == null && length(output.sandbox_subnet_ids) == 0
    error_message = "By default the sandbox outputs should be null or empty."
  }
  assert {
    condition = alltrue([
      for s in concat(
        jsondecode(aws_iam_role_policy.universal_exec[0].policy).Statement,
        jsondecode(aws_iam_policy.agent_exec_boundary[0].policy).Statement,
      ) : !strcontains(jsonencode(s.Action), "bedrock-agentcore:")
    ])
    error_message = "By default the execution role and its boundary should allow no AgentCore action."
  }
}

run "with_sandbox" {
  command = plan

  variables {
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
    enable_sandbox = true
  }

  # The interpreter's id and ARN are known only after apply; give the plan values
  # so the policies and the tag built from them can be checked.
  override_resource {
    target          = aws_bedrockagentcore_code_interpreter.sandbox[0]
    override_during = plan
    values = {
      code_interpreter_id  = "dpa_sandbox-abcdefghij"
      code_interpreter_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:code-interpreter-custom/dpa_sandbox-abcdefghij"
    }
  }

  assert {
    condition     = aws_vpc.sandbox[0].enable_dns_support == false && aws_vpc.sandbox[0].enable_dns_hostnames == false && aws_vpc.sandbox[0].cidr_block == "10.255.0.0/24" && aws_vpc.sandbox[0].assign_generated_ipv6_cidr_block != true
    error_message = "The sandbox VPC should have DNS support and hostnames off and no IPv6 block."
  }
  assert {
    condition = (
      aws_subnet.sandbox[*].availability_zone_id == ["usw2-az1", "usw2-az2"] &&
      aws_subnet.sandbox[*].cidr_block == ["10.255.0.0/25", "10.255.0.128/25"] &&
      alltrue([for s in aws_subnet.sandbox : s.map_public_ip_on_launch == false])
    )
    error_message = "The sandbox should have two private subnets in the first two zones AgentCore supports in us-west-2."
  }
  assert {
    condition = (
      length(aws_security_group.sandbox[0].ingress) == 0 && length(aws_security_group.sandbox[0].egress) == 0 &&
      length(aws_default_security_group.sandbox[0].ingress) == 0 && length(aws_default_security_group.sandbox[0].egress) == 0 &&
      length(aws_default_route_table.sandbox[0].route) == 0
    )
    error_message = "Neither security group of the sandbox VPC should have a rule, and its route table no route."
  }
  assert {
    condition = (
      aws_bedrockagentcore_code_interpreter.sandbox[0].name == "dpa_sandbox" &&
      aws_bedrockagentcore_code_interpreter.sandbox[0].execution_role_arn == null &&
      aws_bedrockagentcore_code_interpreter.sandbox[0].network_configuration[0].network_mode == "VPC" &&
      length(aws_bedrockagentcore_code_interpreter.sandbox[0].network_configuration[0].vpc_config) == 1
    )
    error_message = "The sandbox interpreter should be in VPC mode, with no execution role."
  }
  # The same statement in the role's policy and in its boundary: the four session
  # actions, on the one interpreter.
  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.universal_exec[0].policy).Statement : s if s.Sid == "UseTheSandboxInterpreter"
      ] == [{
        Sid      = "UseTheSandboxInterpreter"
        Effect   = "Allow"
        Action   = ["bedrock-agentcore:StartCodeInterpreterSession", "bedrock-agentcore:InvokeCodeInterpreter", "bedrock-agentcore:GetCodeInterpreterSession", "bedrock-agentcore:StopCodeInterpreterSession"]
        Resource = "arn:aws:bedrock-agentcore:us-west-2:123456789012:code-interpreter-custom/dpa_sandbox-abcdefghij"
    }]
    error_message = "The execution role should start, invoke, get and stop sessions on the sandbox interpreter's ARN only."
  }
  assert {
    condition = (
      [for s in jsondecode(aws_iam_policy.agent_exec_boundary[0].policy).Statement : s if s.Sid == "UseTheSandboxInterpreter"] ==
      [for s in jsondecode(aws_iam_role_policy.universal_exec[0].policy).Statement : s if s.Sid == "UseTheSandboxInterpreter"]
    )
    error_message = "The boundary should carry the same sandbox statement as the execution role's policy."
  }
  assert {
    condition = (
      toset(flatten([for s in jsondecode(aws_iam_role_policy.universal_exec[0].policy).Statement : s.Action])) ==
      toset(flatten([for s in jsondecode(aws_iam_policy.agent_exec_boundary[0].policy).Statement : s.Action]))
    )
    error_message = "With the sandbox, the boundary's actions should still be exactly the execution role's."
  }
  assert {
    condition     = aws_iam_role.deployer.tags["dpa:sandbox-interpreter-id"] == "dpa_sandbox-abcdefghij" && output.sandbox_code_interpreter_id == "dpa_sandbox-abcdefghij"
    error_message = "The deployer role should carry the sandbox interpreter's id."
  }
  assert {
    condition     = !strcontains(aws_iam_policy.deployer.policy, "CodeInterpreter")
    error_message = "The deployer should get no interpreter permission."
  }
}

run "sandbox_in_chosen_zones" {
  command = plan

  variables {
    base_image_uri                = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
    enable_sandbox                = true
    sandbox_vpc_cidr              = "192.168.0.0/26"
    sandbox_availability_zone_ids = ["usw2-az3", "usw2-az1"]
  }

  assert {
    condition     = aws_subnet.sandbox[*].availability_zone_id == ["usw2-az3", "usw2-az1"] && aws_subnet.sandbox[*].cidr_block == ["192.168.0.0/27", "192.168.0.32/27"]
    error_message = "The sandbox subnets should use the given zones and halves of the given CIDR."
  }
}

run "sandbox_without_runtime_is_rejected" {
  command = plan

  variables {
    enable_sandbox = true
  }

  expect_failures = [terraform_data.checks]
}

run "sandbox_with_one_zone_is_rejected" {
  command = plan

  variables {
    enable_sandbox                = true
    sandbox_availability_zone_ids = ["usw2-az1"]
  }

  expect_failures = [var.sandbox_availability_zone_ids]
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
