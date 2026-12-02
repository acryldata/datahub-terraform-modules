# The module and template.yaml must create the same resources, names, policies and
# tags. tests/expected.json is template.yaml rendered for the inputs below by
# scripts/render_template.py; regenerate it whenever template.yaml changes:
#
#   python3 scripts/render_template.py > tests/expected.json
#   terraform init -backend=false && terraform test
#
# The AWS provider is mocked, so this needs no AWS access.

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
  override_data {
    target = data.aws_default_tags.current
    values = { tags = {} }
  }
  override_resource {
    target = aws_bedrockagentcore_agent_runtime.universal[0]
    values = {
      agent_runtime_id  = "dpa_universal-PARITY"
      agent_runtime_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-PARITY"
    }
  }
  override_resource {
    target = aws_bedrockagentcore_agent_runtime_endpoint.stable[0]
    values = { agent_runtime_endpoint_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-PARITY/runtime-endpoint/stable" }
  }
  override_resource {
    target = aws_bedrockagentcore_agent_runtime_endpoint.previous[0]
    values = { agent_runtime_endpoint_arn = "arn:aws:bedrock-agentcore:us-west-2:123456789012:runtime/dpa_universal-PARITY/runtime-endpoint/previous" }
  }
  override_resource {
    target = aws_iam_policy.agent_exec_boundary
    values = { arn = "arn:aws:iam::123456789012:policy/dpa/us-west-2/dpa-us-west-2-agent-exec-boundary" }
  }
  override_resource {
    target = aws_iam_policy.deployer
    values = { arn = "arn:aws:iam::123456789012:policy/dpa/us-west-2/dpa-us-west-2-agent-deployer" }
  }
  override_resource {
    target = aws_iam_role.universal_exec[0]
    values = { arn = "arn:aws:iam::123456789012:role/dpa/us-west-2/dpa-us-west-2-universal-exec" }
  }
  override_resource {
    target = aws_s3_bucket.this["artifacts"]
    values = {
      id  = "dpa-artifacts-123456789012-us-west-2"
      arn = "arn:aws:s3:::dpa-artifacts-123456789012-us-west-2"
    }
  }
  override_resource {
    target = aws_s3_bucket.this["tfstate"]
    values = {
      id  = "dpa-tfstate-123456789012-us-west-2"
      arn = "arn:aws:s3:::dpa-tfstate-123456789012-us-west-2"
    }
  }
}

variables {
  name_prefix                            = "dpa"
  datahub_manager_role_arn               = "arn:aws:iam::210987654321:role/data-agents-manager"
  external_id                            = "parity-external-id"
  tenant_id                              = "parity-tenant"
  base_image_uri                         = "795586375822.dkr.ecr.us-west-2.amazonaws.com/data-agents/universal@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  enable_transaction_search              = true
  transaction_search_indexing_percentage = 7
  noncurrent_artifact_retention_days     = 30
  tags                                   = { Team = "data-platform" }
}

run "same_as_template" {
  command = apply

  variables {
    expected = jsondecode(file("tests/expected.json"))
  }

  assert {
    condition     = output.foundation_version == var.expected.foundation_version
    error_message = "foundation_version differs from the template's."
  }

  # Buckets
  assert {
    condition     = toset(values(local.buckets)) == toset(keys(var.expected.buckets))
    error_message = "Bucket names differ from the template's."
  }
  assert {
    condition = alltrue([for k, b in aws_s3_bucket.this :
    b.tags == tomap(var.expected.buckets[b.bucket].tags)])
    error_message = "Bucket tags differ from the template's."
  }
  assert {
    condition = alltrue([for k, p in aws_s3_bucket_policy.this :
    jsondecode(p.policy) == var.expected.buckets[local.buckets[k]].policy])
    error_message = "Bucket policies differ from the template's."
  }
  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.artifacts.rule[0].noncurrent_version_expiration[0].noncurrent_days == var.expected.buckets[local.buckets["artifacts"]].noncurrent_days
    error_message = "Artifact bucket retention differs from the template's."
  }

  # Managed policies
  assert {
    condition     = toset([aws_iam_policy.agent_exec_boundary.name, aws_iam_policy.deployer.name]) == toset(keys(var.expected.iam_policies))
    error_message = "Managed policy names differ from the template's."
  }
  assert {
    condition = alltrue([for p in [aws_iam_policy.agent_exec_boundary, aws_iam_policy.deployer] :
      jsondecode(p.policy) == var.expected.iam_policies[p.name].policy &&
      p.path == var.expected.iam_policies[p.name].path &&
      p.description == var.expected.iam_policies[p.name].description &&
    jsonencode({ for k, v in p.tags : k => v if !contains(keys(var.tags), k) }) == jsonencode(var.expected.iam_policies[p.name].tags)])
    error_message = "A managed policy's document, path, description or tags differ from the template's."
  }

  # Roles
  assert {
    condition     = toset([aws_iam_role.deployer.name, aws_iam_role.memory_exec.name, aws_iam_role.universal_exec[0].name]) == toset(keys(var.expected.iam_roles))
    error_message = "Role names differ from the template's."
  }
  assert {
    condition = alltrue([for r in [aws_iam_role.deployer, aws_iam_role.memory_exec, aws_iam_role.universal_exec[0]] :
      jsondecode(r.assume_role_policy) == var.expected.iam_roles[r.name].assume_role_policy &&
      r.path == var.expected.iam_roles[r.name].path &&
      r.description == var.expected.iam_roles[r.name].description &&
      r.max_session_duration == var.expected.iam_roles[r.name].max_session_duration &&
    r.tags == tomap(var.expected.iam_roles[r.name].tags)])
    error_message = "A role's trust policy, path, description, session length or tags differ from the template's."
  }
  assert {
    condition     = aws_iam_role.universal_exec[0].permissions_boundary == var.expected.iam_roles[aws_iam_role.universal_exec[0].name].permissions_boundary
    error_message = "The universal execution role's boundary differs from the template's."
  }
  assert {
    condition     = [aws_iam_role_policy_attachment.deployer.policy_arn] == var.expected.iam_roles[aws_iam_role.deployer.name].managed_policies
    error_message = "The deployer role's managed policies differ from the template's."
  }
  assert {
    condition = alltrue([for role, p in { (aws_iam_role.memory_exec.name) = aws_iam_role_policy.memory_exec, (aws_iam_role.universal_exec[0].name) = aws_iam_role_policy.universal_exec[0] } :
      keys(var.expected.iam_roles[role].inline_policies) == [p.name] &&
    jsondecode(p.policy) == var.expected.iam_roles[role].inline_policies[p.name]])
    error_message = "A role's inline policy differs from the template's."
  }

  # Runtime and endpoints
  assert {
    condition = (
      aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_name == var.expected.runtime.name &&
      aws_bedrockagentcore_agent_runtime.universal[0].description == var.expected.runtime.description &&
      aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_artifact[0].container_configuration[0].container_uri == var.expected.runtime.container_uri &&
      aws_bedrockagentcore_agent_runtime.universal[0].platform_version == var.expected.runtime.platform_version &&
      aws_bedrockagentcore_agent_runtime.universal[0].network_configuration[0].network_mode == var.expected.runtime.network_mode &&
      aws_bedrockagentcore_agent_runtime.universal[0].protocol_configuration[0].server_protocol == var.expected.runtime.server_protocol &&
      aws_bedrockagentcore_agent_runtime.universal[0].lifecycle_configuration[0].idle_runtime_session_timeout == var.expected.runtime.idle_runtime_session_timeout &&
      aws_bedrockagentcore_agent_runtime.universal[0].lifecycle_configuration[0].max_lifetime == var.expected.runtime.max_lifetime &&
      aws_bedrockagentcore_agent_runtime.universal[0].tags == tomap(var.expected.runtime.tags)
    )
    error_message = "The universal runtime differs from the template's."
  }
  assert {
    condition = toset(keys({ stable = 1, previous = 1 })) == toset(keys(var.expected.endpoints)) && alltrue([for k, e in { stable = aws_bedrockagentcore_agent_runtime_endpoint.stable[0], previous = aws_bedrockagentcore_agent_runtime_endpoint.previous[0] } :
      e.name == k && e.agent_runtime_version == var.expected.endpoints[k].version &&
      e.description == var.expected.endpoints[k].description &&
    e.tags == tomap(var.expected.endpoints[k].tags)])
    error_message = "The endpoints differ from the template's."
  }
  assert {
    condition = toset([for p in aws_bedrockagentcore_resource_policy.invoke : p.resource_arn]) == toset(keys(var.expected.resource_policies)) && alltrue([for p in aws_bedrockagentcore_resource_policy.invoke :
    jsondecode(p.policy) == var.expected.resource_policies[p.resource_arn]])
    error_message = "The invoke resource policies differ from the template's."
  }

  # Transaction Search
  assert {
    condition = (
      keys(var.expected.log_resource_policies) == [aws_cloudwatch_log_resource_policy.transaction_search[0].policy_name] &&
      jsondecode(aws_cloudwatch_log_resource_policy.transaction_search[0].policy_document) == var.expected.log_resource_policies[aws_cloudwatch_log_resource_policy.transaction_search[0].policy_name] &&
      aws_xray_indexing_rule.default[0].rule[0].probabilistic[0].desired_sampling_percentage == var.expected.transaction_search_indexing_percentage
    )
    error_message = "Transaction Search differs from the template's."
  }
}
