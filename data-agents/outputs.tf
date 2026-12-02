# The outputs DataHub's account linking page asks for are deployer_role_arn,
# runtime_arn, stable_endpoint_arn, previous_endpoint_arn and foundation_version.

output "deployer_role_arn" {
  description = "ARN of the deployer role DataHub assumes (with external_id) to roll the universal runtime's image. Paste it into DataHub's account linking page."
  value       = aws_iam_role.deployer.arn
}

output "runtime_arn" {
  description = "ARN of the universal AgentCore runtime (<name_prefix>_universal) that runs every DataHub agent. Null without base_image_uri."
  value       = local.runtime ? aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_arn : null
}

output "runtime_id" {
  description = "ID of the universal AgentCore runtime. Null without base_image_uri."
  value       = local.runtime ? aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_id : null
}

output "stable_endpoint_arn" {
  description = "ARN of the runtime's stable endpoint, which DataHub invokes. Null without base_image_uri."
  value       = local.runtime ? aws_bedrockagentcore_agent_runtime_endpoint.stable[0].agent_runtime_endpoint_arn : null
}

output "previous_endpoint_arn" {
  description = "ARN of the runtime's previous endpoint, kept on the last good version for rollback. Null without base_image_uri."
  value       = local.runtime ? aws_bedrockagentcore_agent_runtime_endpoint.previous[0].agent_runtime_endpoint_arn : null
}

output "foundation_version" {
  description = "Version of the installed foundation, the same as the quick-create template's (template.yaml). Also the deployer role's dpa:foundation-version tag."
  value       = local.template_version
}

output "universal_exec_role_arn" {
  description = "ARN of the universal runtime's execution role. Run-as roles (modules/run-as-role) trust it. The role exists only with base_image_uri set."
  value       = local.universal_exec_role_arn
  # Known at plan time. Waits for the role, so run-as roles are created after it.
  depends_on = [aws_iam_role.universal_exec]
}

output "agent_exec_boundary_arn" {
  description = "ARN of the agent permissions boundary that caps the universal runtime's execution role. Not meant for run-as roles: it allows no access to your data."
  value       = aws_iam_policy.agent_exec_boundary.arn
}

output "memory_exec_role_arn" {
  description = "ARN of the shared AgentCore Memory execution role."
  value       = aws_iam_role.memory_exec.arn
}

output "artifact_bucket_name" {
  description = "Name of the versioned agent artifact bucket."
  value       = aws_s3_bucket.this["artifacts"].id
}

output "state_bucket_name" {
  description = "Name of the bucket for the per-agent stacks' Terraform state."
  value       = aws_s3_bucket.this["tfstate"].id
}

output "template_version" {
  description = "Version of the foundation in this module release. Kept for compatibility; the same as foundation_version."
  value       = local.template_version
}

output "published_template_url" {
  description = "URL where DataHub publishes the same foundation as a CloudFormation template, for the quick-create link."
  value       = local.published_template_url
}
