# Installs DataHub's data agents foundation as native Terraform resources.
#
# template.yaml in this directory is the same foundation as a CloudFormation
# template, which DataHub publishes for the quick-create link. The two must create
# the same resources, names, policies and tags: tests/parity.tftest.hcl checks it
# against tests/expected.json, which scripts/render_template.py renders from
# template.yaml. See README.md, "Two implementations".
data "aws_region" "current" {
  region = var.region
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_default_tags" "current" {}

locals {
  # The foundation version is the template's (Mappings.Foundation.Version.Number),
  # so both implementations report the same one.
  template_version = regex("Foundation:\\s+Version:\\s+Number:\\s+\"([0-9]+)\"", file("${path.module}/template.yaml"))[0]
  # Where DataHub publishes the same foundation for quick-create.
  published_template_url = "https://acryl-agentcore-foundation-templates.s3.us-west-2.amazonaws.com/v${local.template_version}/template.yaml"

  p          = var.name_prefix
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  iam_prefix = "arn:${local.partition}:iam::${local.account_id}"
  iam_path   = "/${local.p}/${local.region}/"
  iam_name   = "${local.p}-${local.region}"

  deployer_role_arn       = "${local.iam_prefix}:role${local.iam_path}${local.iam_name}-deployer"
  universal_exec_role_arn = "${local.iam_prefix}:role${local.iam_path}${local.iam_name}-universal-exec"

  agentcore_arn = "arn:${local.partition}:bedrock-agentcore:${local.region}:${local.account_id}"
  logs_arn      = "arn:${local.partition}:logs:${local.region}:${local.account_id}"

  # No base image means no universal runtime, execution role, endpoints or invoke
  # policies, like the template's UniversalRuntime condition.
  runtime = var.base_image_uri != null

  vpc = var.network_mode == "VPC"

  # The manager role's account, trusted as "<account>:root" and matched by ARN.
  manager_account_id = split(":", var.datahub_manager_role_arn)[4]

  # IAM and CloudFormation allow only letters, digits, spaces and _ . : / = + - @
  # in tags; AWS rejects a comma, for example. Drop other characters from the keys
  # and values of var.tags and the provider's default tags. The cleaned-up value
  # overrides the provider's default on each resource.
  tag_invalid = "/[^\\p{L}\\p{Z}\\p{N}_.:/=+@-]/"
  tags = {
    for k, v in merge(data.aws_default_tags.current.tags, var.tags) :
    replace(k, local.tag_invalid, "") => replace(v, local.tag_invalid, "")
    if replace(k, local.tag_invalid, "") != ""
  }
}
