# Checks with a mocked AWS provider: no AWS access needed. Most runs plan; the two
# that read the invoke policies apply (mocked), since those name ARNs known only then.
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

  # Valid ARNs for the runs that apply (mocked, no AWS) to check the invoke policies,
  # which name these ARNs. No override_during: it needs Terraform 1.11, and init
  # parses this file with whatever Terraform the caller runs.
  override_resource {
    target = aws_bedrockagentcore_agent_runtime.universal
    values = {
      agent_runtime_id  = "dpa_universal-abcdefghij"
      agent_runtime_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-abcdefghij"
    }
  }

  override_resource {
    target = aws_bedrockagentcore_agent_runtime_endpoint.stable
    values = {
      agent_runtime_endpoint_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-abcdefghij/runtime-endpoint/stable"
    }
  }

  # Applying needs real-looking ARNs for these too (a permissions boundary, an attachment).
  override_resource {
    target = aws_iam_policy.agent_exec_boundary
    values = { arn = "arn:aws:iam::123456789012:policy/dpa/us-west-2/dpa-us-west-2-agent-exec-boundary" }
  }

  override_resource {
    target = aws_iam_policy.deployer
    values = { arn = "arn:aws:iam::123456789012:policy/dpa/us-west-2/dpa-us-west-2-agent-deployer" }
  }

  override_resource {
    target = aws_iam_role.universal_exec
    values = { arn = "arn:aws:iam::123456789012:role/dpa/us-west-2/dpa-us-west-2-universal-exec" }
  }

  override_resource {
    target = aws_iam_role.deployer
    values = { arn = "arn:aws:iam::123456789012:role/dpa/us-west-2/dpa-us-west-2-deployer" }
  }

  override_resource {
    target = aws_bedrockagentcore_agent_runtime_endpoint.previous
    values = {
      agent_runtime_endpoint_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-abcdefghij/runtime-endpoint/previous"
    }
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

# tenant_id/external_id, the form from before tenants, render exactly what they
# rendered then, so existing installs plan with no changes.
run "one_tenant_form_is_unchanged" {
  # apply (mocked): the invoke policies name ARNs known only after apply.
  command = apply

  variables {
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  assert {
    condition = aws_iam_role.deployer.assume_role_policy == jsonencode({
      Version = "2012-10-17"
      Statement = [
        {
          Sid       = "AssumeWithExternalId"
          Effect    = "Allow"
          Principal = { AWS = "arn:aws:iam::210987654321:root" }
          Action    = "sts:AssumeRole"
          Condition = {
            StringEquals = {
              "sts:ExternalId"          = "test-external-id"
              "aws:PrincipalTag/tenant" = "test-tenant"
            }
            ArnLike = { "aws:PrincipalArn" = "arn:aws:iam::210987654321:role/data-agents-manager" }
          }
        },
        {
          Sid       = "AcceptSessionTags"
          Effect    = "Allow"
          Principal = { AWS = "arn:aws:iam::210987654321:root" }
          Action    = "sts:TagSession"
          Condition = { ArnLike = { "aws:PrincipalArn" = "arn:aws:iam::210987654321:role/data-agents-manager" } }
        },
      ]
    })
    error_message = "tenant_id/external_id should render the deployer trust exactly as before tenants."
  }
  assert {
    condition     = jsondecode(aws_bedrockagentcore_resource_policy.invoke["stable"].policy).Statement[0].Condition.StringEquals["aws:PrincipalTag/tenant"] == "test-tenant"
    error_message = "With one tenant, the invoke policies should keep a plain string tenant condition."
  }
}

run "one_tenant_in_tenants_matches_the_old_form" {
  command = plan

  variables {
    tenant_id   = null
    external_id = null
    tenants     = { "test-tenant" = "test-external-id" }
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role.deployer.assume_role_policy).Statement : s.Sid] == ["AssumeWithExternalId", "AcceptSessionTags"]
    error_message = "One tenant in tenants should render the same statements as tenant_id/external_id."
  }
}

run "several_tenants" {
  # apply (mocked): the invoke policies name ARNs known only after apply.
  command = apply

  variables {
    tenant_id      = null
    external_id    = null
    tenants        = { "tenant-b" = "external-b", "tenant-a" = "external-a" }
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  # Each assume statement pairs one tenant's tag with that tenant's external id.
  assert {
    condition = {
      for s in jsondecode(aws_iam_role.deployer.assume_role_policy).Statement :
      s.Condition.StringEquals["aws:PrincipalTag/tenant"] => s.Condition.StringEquals["sts:ExternalId"]
      if s.Action == "sts:AssumeRole"
    } == { "tenant-a" = "external-a", "tenant-b" = "external-b" }
    error_message = "The deployer trust should have one statement per tenant, pairing its tag with its external id."
  }
  assert {
    condition     = [for s in jsondecode(aws_iam_role.deployer.assume_role_policy).Statement : s.Sid] == ["AssumeWithExternalId1", "AssumeWithExternalId2", "AcceptSessionTags"]
    error_message = "Statement ids should be unique."
  }
  assert {
    condition = alltrue([
      for k in ["runtime", "stable", "previous"] :
      jsondecode(aws_bedrockagentcore_resource_policy.invoke[k].policy).Statement[0].Condition.StringEquals["aws:PrincipalTag/tenant"] == ["tenant-a", "tenant-b"]
    ])
    error_message = "The invoke policies should allow every tenant's sessions."
  }
}

run "no_tenants" {
  command = plan

  variables {
    tenant_id      = null
    external_id    = null
    base_image_uri = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role.deployer.assume_role_policy).Statement : s.Action] == ["sts:TagSession"]
    error_message = "With no tenants, nobody should be able to assume the deployer role."
  }
  assert {
    condition     = length(aws_bedrockagentcore_resource_policy.invoke) == 0 && length(aws_bedrockagentcore_agent_runtime.universal) == 1
    error_message = "With no tenants, the runtime should be installed with no invoke policies."
  }
}

run "tenant_id_without_external_id_is_rejected" {
  command = plan

  variables {
    external_id = null
  }

  expect_failures = [terraform_data.checks]
}

run "tenant_in_both_forms_is_rejected" {
  command = plan

  variables {
    tenants = { "test-tenant" = "another-external-id" }
  }

  expect_failures = [terraform_data.checks]
}

run "shared_external_id_is_rejected" {
  command = plan

  variables {
    tenant_id   = null
    external_id = null
    tenants     = { "tenant-a" = "same-id", "tenant-b" = "same-id" }
  }

  expect_failures = [var.tenants]
}

run "bad_tenant_id_is_rejected" {
  command = plan

  variables {
    tenant_id   = null
    external_id = null
    tenants     = { "Tenant_A" = "external-a" }
  }

  expect_failures = [var.tenants]
}

run "too_many_tenants_is_rejected" {
  command = plan

  variables {
    tenant_id   = null
    external_id = null
    tenants     = { for i in range(20) : "tenant-${i}" => "external-id-${i}-KiFew1H4fvB1lffEZPyP17IYyqZdriZt" }
  }

  expect_failures = [aws_iam_role.deployer]
}

