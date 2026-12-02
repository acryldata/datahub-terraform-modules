output "role_arn" {
  description = "ARN of the run-as role. Paste it into the agent's \"Run as role\" setting in DataHub."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the run-as role."
  value       = aws_iam_role.this.name
}

output "bedrock_policy_json" {
  description = "The role's Bedrock model policy, or null when bedrock_model_access is false."
  value       = var.bedrock_model_access ? data.aws_iam_policy_document.bedrock.json : null
}

output "trust_policy_json" {
  description = "The role's trust policy."
  value       = data.aws_iam_policy_document.trust.json
}
