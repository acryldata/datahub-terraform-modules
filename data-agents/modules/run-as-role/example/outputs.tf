# Paste this into the agent's "Run as role" setting in DataHub.
output "role_arn" {
  description = "Run-as role for the s3-reader agent."
  value       = module.run_as.role_arn
}
