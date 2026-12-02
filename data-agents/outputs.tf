# The outputs DataHub's account linking page asks for are deployer_role_arn,
# runtime_arn, stable_endpoint_arn, previous_endpoint_arn and foundation_version.

output "deployer_role_arn" {
  description = "ARN of the deployer role DataHub assumes (with external_id) to roll the universal runtime's image. Paste it into DataHub's account linking page."
  value       = local.deployer_role_arn
  # Known at plan time. Waits for the stack, so dependants are created after it.
  depends_on = [aws_cloudformation_stack.foundation]
}

output "runtime_arn" {
  description = "ARN of the universal AgentCore runtime (<name_prefix>_universal) that runs every DataHub agent."
  value       = aws_cloudformation_stack.foundation.outputs["UniversalRuntimeArn"]
}

output "runtime_id" {
  description = "ID of the universal AgentCore runtime."
  value       = aws_cloudformation_stack.foundation.outputs["UniversalRuntimeId"]
}

output "stable_endpoint_arn" {
  description = "ARN of the runtime's stable endpoint, which DataHub invokes."
  value       = "${aws_cloudformation_stack.foundation.outputs["UniversalRuntimeArn"]}/runtime-endpoint/stable"
}

output "previous_endpoint_arn" {
  description = "ARN of the runtime's previous endpoint, kept on the last good version for rollback."
  value       = "${aws_cloudformation_stack.foundation.outputs["UniversalRuntimeArn"]}/runtime-endpoint/previous"
}

output "foundation_version" {
  description = "Version of the installed foundation template."
  value       = aws_cloudformation_stack.foundation.outputs["FoundationVersion"]
}

output "universal_exec_role_arn" {
  description = "ARN of the universal runtime's execution role. Run-as roles (modules/run-as-role) trust it."
  value       = local.universal_exec_role_arn
  # Known at plan time. Waits for the stack, so dependants are created after it.
  depends_on = [aws_cloudformation_stack.foundation]
}

output "agent_exec_boundary_arn" {
  description = "ARN of the agent permissions boundary that caps the universal runtime's execution role. Not meant for run-as roles: it allows no access to your data."
  value       = local.agent_exec_boundary_arn
  # Known at plan time. Waits for the stack, so dependants are created after it.
  depends_on = [aws_cloudformation_stack.foundation]
}

output "stack_id" {
  description = "ID of the CloudFormation stack."
  value       = aws_cloudformation_stack.foundation.id
}

output "template_version" {
  description = "Version of the foundation template in this module release (template.yaml). Known at plan, unlike foundation_version."
  value       = local.template_version
}

output "published_template_url" {
  description = "URL where DataHub publishes the same template for the CloudFormation quick-create link."
  value       = local.published_template_url
}
