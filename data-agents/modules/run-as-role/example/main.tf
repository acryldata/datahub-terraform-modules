provider "aws" {
  region = "us-west-2"
}

# A run-as role for an agent, when the foundation was installed some other way
# (for example with the CloudFormation quick-create link). Take the execution role
# ARN from the stack's UniversalExecRoleArn output.
module "run_as" {
  source = "../"

  agent_key               = "s3-reader"
  universal_exec_role_arn = "arn:aws:iam::123456789012:role/dpa/us-west-2/dpa-us-west-2-universal-exec"
  managed_policy_arns = {
    s3_read_only = "arn:aws:iam::aws:policy/AmazonS3ReadOnlyAccess"
  }
}
