# Installs DataHub's data agents foundation: the IAM roles and policies, the
# universal AgentCore runtime with its endpoints, and optionally Transaction Search.
data "aws_region" "current" {
  region = var.region
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

locals {
  # The foundation's version, which DataHub reads from the deployer role's
  # dpa:foundation-version tag. Bump it when a release changes what DataHub can
  # rely on (roles, policies, endpoints).
  foundation_version = "4"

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
  # policies.
  runtime = var.base_image_uri != null

  vpc = var.network_mode == "VPC"

  # The manager role's account, trusted as "<account>:root" and matched by ARN.
  manager_account_id = split(":", var.datahub_manager_role_arn)[4]

  # Tenant id => external id. tenant_id/external_id are the one-tenant form from
  # before tenants; the checks resource rejects using both for one tenant.
  legacy_tenant = var.tenant_id == null ? [] : [var.tenant_id]
  tenants = merge(
    { for t in local.legacy_tenant : t => var.external_id },
    var.tenants,
  )
  tenant_ids = sort(keys(local.tenants))

  tags = var.tags
}
