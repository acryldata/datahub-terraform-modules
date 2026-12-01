# Paste these into DataHub's account linking page.
output "deployer_role_arn" {
  description = "Deployer role DataHub assumes to roll the universal runtime's image."
  value       = module.data_agents.deployer_role_arn
}

output "runtime_arn" {
  description = "The universal AgentCore runtime."
  value       = module.data_agents.runtime_arn
}

output "stable_endpoint_arn" {
  description = "The runtime's stable endpoint, which DataHub invokes."
  value       = module.data_agents.stable_endpoint_arn
}

output "previous_endpoint_arn" {
  description = "The runtime's previous endpoint, for rollback."
  value       = module.data_agents.previous_endpoint_arn
}

output "foundation_version" {
  description = "Installed foundation template version."
  value       = module.data_agents.foundation_version
}

# Paste this into the agent's "Run as role" setting in DataHub.
output "s3_reader_run_as_role_arn" {
  description = "Run-as role for the s3-reader agent."
  value       = module.run_as_s3_reader.role_arn
}
