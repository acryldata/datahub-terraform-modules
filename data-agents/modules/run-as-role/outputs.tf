output "role_arn" {
  description = "ARN of the run-as role. Paste it into the agent's \"Run as role\" setting in DataHub."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the run-as role."
  value       = aws_iam_role.this.name
}

output "trust_policy_json" {
  description = "The role's trust policy."
  value       = data.aws_iam_policy_document.trust.json
}
