# Installs DataHub's data agents foundation by wrapping the CloudFormation
# template in this directory (template.yaml). DataHub publishes the same file
# for the CloudFormation quick-create link, so both produce the identical
# stack. See README.md, "Design".
data "aws_region" "current" {
  region = var.region
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_default_tags" "current" {}

locals {
  template_body = file("${path.module}/template.yaml")
  # The template's own version (Mappings.Foundation.Version.Number), known at plan.
  template_version = regex("Foundation:\\s+Version:\\s+Number:\\s+\"([0-9]+)\"", local.template_body)[0]
  # Where DataHub publishes this same file for quick-create.
  published_template_url = "https://acryl-agentcore-foundation-templates.s3.us-west-2.amazonaws.com/v${local.template_version}/template.yaml"

  # CloudFormation stack tags allow only letters, digits, spaces and _ . : / = + - @,
  # though resource tags allow more (a comma, for example). Drop other characters
  # from the keys and values of var.tags and the provider's default tags, so
  # CreateStack doesn't fail. The sanitized value wins over the provider's.
  cfn_tag_invalid = "/[^\\p{L}\\p{Z}\\p{N}_.:/=+@-]/"
  stack_tags = {
    for k, v in merge(data.aws_default_tags.current.tags, var.tags) :
    replace(k, local.cfn_tag_invalid, "") => replace(v, local.cfn_tag_invalid, "")
    if replace(k, local.cfn_tag_invalid, "") != ""
  }

  stack_name = coalesce(var.stack_name, "${var.name_prefix}-agentcore-foundation")

  vpc = var.network_mode == "VPC"

  # IAM ARNs are built from the template's naming, not read from the stack outputs:
  # CloudFormation outputs are unknown during every stack update, which would make
  # anything built on them (such as a run-as role's name and path) plan a replacement.
  region     = data.aws_region.current.region
  iam_prefix = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}"
  iam_path   = "${var.name_prefix}/${local.region}"
  iam_name   = "${var.name_prefix}-${local.region}"

  deployer_role_arn       = "${local.iam_prefix}:role/${local.iam_path}/${local.iam_name}-deployer"
  universal_exec_role_arn = "${local.iam_prefix}:role/${local.iam_path}/${local.iam_name}-universal-exec"
  agent_exec_boundary_arn = "${local.iam_prefix}:policy/${local.iam_path}/${local.iam_name}-agent-exec-boundary"

  # Optional parameters are left out when unset, so the template's own defaults
  # apply and the module works with template versions that lack them.
  # No base image means no universal runtime: the template then skips the
  # runtime, its execution role, endpoints and invoke policies.
  runtime = var.base_image_uri != null

  optional_parameters = {
    BaseImageUri                = var.base_image_uri
    AgentImageRegistryAccountId = var.agent_image_registry_account_id
    NetworkMode                 = local.vpc ? var.network_mode : null
    SubnetIds                   = local.vpc ? join(",", var.vpc_config.subnet_ids) : null
    SecurityGroupIds            = local.vpc ? join(",", var.vpc_config.security_group_ids) : null
  }

  parameters = merge(
    {
      NamePrefix                  = var.name_prefix
      TrustedDeployerPrincipalArn = var.datahub_manager_role_arn
      ExternalId                  = var.external_id
      TenantId                    = var.tenant_id
      EnableTransactionSearch     = tostring(var.enable_transaction_search)
    },
    { for k, v in local.optional_parameters : k => v if v != null },
  )
}

resource "aws_cloudformation_stack" "foundation" {
  name          = local.stack_name
  region        = var.region
  template_body = local.template_body
  parameters    = local.parameters
  capabilities  = ["CAPABILITY_NAMED_IAM"]
  iam_role_arn  = var.cloudformation_role_arn

  tags = local.stack_tags

  timeouts {
    create = var.timeouts.create
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  lifecycle {
    precondition {
      condition     = !local.vpc || try(length(var.vpc_config.subnet_ids) > 0 && length(var.vpc_config.security_group_ids) > 0, false)
      error_message = "network_mode = \"VPC\" needs vpc_config with at least one subnet and one security group."
    }

    # Template version 2 creates a PUBLIC runtime only. Drop this check once the
    # template takes NetworkMode, SubnetIds and SecurityGroupIds.
    precondition {
      condition     = !local.vpc
      error_message = "This module's foundation template (version ${local.template_version}) supports network_mode = \"PUBLIC\" only. VPC mode needs a later module release."
    }
  }
}
