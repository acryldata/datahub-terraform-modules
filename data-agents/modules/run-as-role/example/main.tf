provider "aws" {
  region = "us-west-2"
}

# A run-as role for an agent, when the foundation is managed elsewhere (another
# Terraform state, for example). Take the execution role ARN from that state's
# universal_exec_role_arn output.
module "run_as" {
  source = "../"

  agent_key               = "s3-reader"
  universal_exec_role_arn = "arn:aws:iam::123456789012:role/dpa/us-west-2/dpa-us-west-2-universal-exec"
  managed_policy_arns = {
    s3_read_only = "arn:aws:iam::aws:policy/AmazonS3ReadOnlyAccess"
  }
}
