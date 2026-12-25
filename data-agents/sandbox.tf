# The optional sandbox: one custom AgentCore Code Interpreter in a locked VPC, where
# agents run code. A sandbox is one session of that interpreter: its own microVM,
# with no AWS role (the interpreter has no execution role) and no network. Off by
# default.
#
# The VPC exists only to give the interpreter's network interfaces nowhere to go:
# no DNS, no internet or NAT gateway, no endpoints, no peering, no routes but the
# local one, and a security group without rules in either direction.
locals {
  sandbox = var.enable_sandbox

  # Availability Zone IDs AgentCore supports for VPC resources:
  # https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/agentcore-vpc.html#agentcore-supported-azs
  # A subnet in any other zone makes the interpreter's create fail.
  sandbox_supported_zone_ids = {
    "us-east-1"      = ["use1-az1", "use1-az2", "use1-az4"]
    "us-east-2"      = ["use2-az1", "use2-az2", "use2-az3"]
    "us-west-1"      = ["usw1-az1", "usw1-az3"]
    "us-west-2"      = ["usw2-az1", "usw2-az2", "usw2-az3"]
    "ap-southeast-5" = ["apse5-az1", "apse5-az2", "apse5-az3"]
    "ap-south-1"     = ["aps1-az1", "aps1-az2", "aps1-az3"]
    "ap-south-2"     = ["aps2-az1", "aps2-az2", "aps2-az3"]
    "ap-northeast-2" = ["apne2-az1", "apne2-az2", "apne2-az3"]
    "ap-southeast-1" = ["apse1-az1", "apse1-az2", "apse1-az3"]
    "ap-southeast-2" = ["apse2-az1", "apse2-az2", "apse2-az3"]
    "ap-southeast-7" = ["apse7-az1", "apse7-az2", "apse7-az3"]
    "ap-northeast-1" = ["apne1-az1", "apne1-az2", "apne1-az4"]
    "ca-central-1"   = ["cac1-az1", "cac1-az2", "cac1-az4"]
    "eu-central-1"   = ["euc1-az1", "euc1-az2", "euc1-az3"]
    "eu-west-1"      = ["euw1-az1", "euw1-az2", "euw1-az3"]
    "eu-west-2"      = ["euw2-az1", "euw2-az2", "euw2-az3"]
    "eu-south-1"     = ["eus1-az1", "eus1-az2", "eus1-az3"]
    "eu-west-3"      = ["euw3-az1", "euw3-az2", "euw3-az3"]
    "eu-south-2"     = ["eus2-az1", "eus2-az2", "eus2-az3"]
    "eu-north-1"     = ["eun1-az1", "eun1-az2", "eun1-az3"]
    "sa-east-1"      = ["sae1-az1", "sae1-az2", "sae1-az3"]
    "us-gov-west-1"  = ["usgw1-az1", "usgw1-az2", "usgw1-az3"]
  }

  # Two zones: the ones given, else the region's first two supported ones. Empty
  # for a region the table doesn't know, which the check in iam.tf rejects.
  sandbox_region_zone_ids = lookup(local.sandbox_supported_zone_ids, local.region, [])
  sandbox_zone_ids = !local.sandbox ? [] : (
    var.sandbox_availability_zone_ids != null
    ? var.sandbox_availability_zone_ids
    : slice(local.sandbox_region_zone_ids, 0, min(2, length(local.sandbox_region_zone_ids)))
  )

  sandbox_name = "${local.p}-sandbox"

  # Start, use and stop sessions of the one interpreter. No list, create, delete
  # or tag action, and no other interpreter (AWS's managed one included).
  sandbox_session_actions = [
    "bedrock-agentcore:StartCodeInterpreterSession",
    "bedrock-agentcore:InvokeCodeInterpreter",
    "bedrock-agentcore:GetCodeInterpreterSession",
    "bedrock-agentcore:StopCodeInterpreterSession",
  ]

  # The same statement goes into the execution role's policy and its boundary.
  sandbox_statements = local.sandbox ? [{
    Sid      = "UseTheSandboxInterpreter"
    Effect   = "Allow"
    Action   = local.sandbox_session_actions
    Resource = aws_bedrockagentcore_code_interpreter.sandbox[0].code_interpreter_arn
  }] : []
}

resource "aws_vpc" "sandbox" {
  count = local.sandbox ? 1 : 0

  region     = var.region
  cidr_block = var.sandbox_vpc_cidr

  # No resolver in the VPC: a name lookup from a sandbox gets no answer, so data
  # can't leave through DNS.
  enable_dns_support   = false
  enable_dns_hostnames = false

  tags = merge(local.tags, { Name = local.sandbox_name })
}

# One private subnet in each of two zones AgentCore supports. They use the VPC's
# main route table, which has the local route only.
resource "aws_subnet" "sandbox" {
  count = length(local.sandbox_zone_ids)

  region                  = var.region
  vpc_id                  = aws_vpc.sandbox[0].id
  availability_zone_id    = local.sandbox_zone_ids[count.index]
  cidr_block              = cidrsubnet(var.sandbox_vpc_cidr, 1, count.index)
  map_public_ip_on_launch = false

  tags = merge(local.tags, { Name = "${local.sandbox_name}-${local.sandbox_zone_ids[count.index]}" })
}

# The VPC's main route table, adopted so Terraform removes any route added to it.
resource "aws_default_route_table" "sandbox" {
  count = local.sandbox ? 1 : 0

  region                 = var.region
  default_route_table_id = aws_vpc.sandbox[0].default_route_table_id
  route                  = []

  tags = merge(local.tags, { Name = local.sandbox_name })
}

# The VPC's default security group, adopted to strip the rules AWS creates it with
# (all traffic in from itself, all traffic out). Nothing uses it.
resource "aws_default_security_group" "sandbox" {
  count = local.sandbox ? 1 : 0

  region  = var.region
  vpc_id  = aws_vpc.sandbox[0].id
  ingress = []
  egress  = []

  tags = merge(local.tags, { Name = "${local.sandbox_name}-default-unused" })
}

# The interpreter's security group: no rules in either direction. The empty lists
# are explicit so Terraform removes the allow-all egress rule AWS adds to a new
# group, and any rule added later.
resource "aws_security_group" "sandbox" {
  count = local.sandbox ? 1 : 0

  region      = var.region
  name        = local.sandbox_name
  description = "DataHub agent sandbox: no traffic in or out."
  vpc_id      = aws_vpc.sandbox[0].id
  ingress     = []
  egress      = []

  tags = merge(local.tags, { Name = local.sandbox_name })
}

# No execution_role_arn: code in a sandbox has no AWS credentials. AgentCore
# reaches the VPC through its service-linked role
# AWSServiceRoleForBedrockAgentCoreNetwork, which it creates on first use.
resource "aws_bedrockagentcore_code_interpreter" "sandbox" {
  count = local.sandbox ? 1 : 0

  region      = var.region
  name        = "${local.p}_sandbox"
  description = "DataHub agent sandbox: code runs here with no AWS role and no network."

  network_configuration {
    network_mode = "VPC"

    vpc_config {
      subnets         = aws_subnet.sandbox[*].id
      security_groups = [aws_security_group.sandbox[0].id]
    }
  }

  tags = local.tags

  # The rules are stripped from both security groups before any sandbox can start.
  depends_on = [aws_default_security_group.sandbox, aws_default_route_table.sandbox]
}
