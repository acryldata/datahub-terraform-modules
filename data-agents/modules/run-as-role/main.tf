# A per-agent run-as role. The universal runtime runs every DataHub agent with one
# execution role; for an agent that needs an AWS identity of its own, the runtime
# assumes this role at the start of each of that agent's sessions. The trust lets
# only that agent's sessions in, and makes each session's id the role session name
# so CloudTrail shows which run used the role.
locals {
  # arn:<partition>:iam::<account>:role/<prefix>/<region>/<name>
  exec_role = regex("^arn:(?P<partition>aws[a-z-]*):iam::(?P<account>[0-9]{12}):role/(?P<prefix>[a-z][a-z0-9]{1,9})/(?P<region>[a-z0-9-]+)/[^/]+$", var.universal_exec_role_arn)

  # The universal execution role may assume only roles under this path.
  path = "/${local.exec_role.prefix}/${local.exec_role.region}/run-as/"
  # "run-as-" keeps agent keys such as "deployer" from colliding with the
  # foundation's own role names, which are unique per account whatever the path.
  name = coalesce(var.name, "${local.exec_role.prefix}-${local.exec_role.region}-run-as-${var.agent_key}")

  # Claude Code in the universal runtime calls Bedrock as this role for the whole
  # run, so the role needs model access besides what the agent itself does. The
  # default matches the universal execution role's: any foundation model in any
  # region (cross-region inference profiles route there) and this account's
  # inference profiles.
  bedrock_model_arns = coalesce(var.bedrock_model_arns, [
    "arn:${local.exec_role.partition}:bedrock:*::foundation-model/*",
    "arn:${local.exec_role.partition}:bedrock:*:${local.exec_role.account}:inference-profile/*",
    "arn:${local.exec_role.partition}:bedrock:*:${local.exec_role.account}:application-inference-profile/*",
  ])
}

data "aws_iam_policy_document" "trust" {
  statement {
    sid     = "UniversalRuntimeSessionsOfThisAgent"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = [var.universal_exec_role_arn]
    }

    # The AgentCore runtime session id, which DataHub sets to "<agent_key>.<id>".
    # Only sessions of this agent match. The id is also the role session name below,
    # which AWS caps at 64 characters.
    condition {
      test     = "StringLike"
      variable = "aws:AgentCoreRuntimeSourceSid"
      values   = ["${var.agent_key}.*"]
    }

    # The role session name must be that same session id, so every assumed-role
    # session (and its CloudTrail entries) names the run.
    condition {
      test     = "StringEquals"
      variable = "sts:RoleSessionName"
      values   = ["$${aws:AgentCoreRuntimeSourceSid}"]
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = local.name
  path                 = local.path
  description          = "Run-as role for DataHub agent ${var.agent_key}."
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  permissions_boundary = var.permissions_boundary_arn
  # Assumed from a role session (role chaining), which AWS caps at one hour.
  max_session_duration = 3600

  tags = var.tags

  lifecycle {
    precondition {
      condition     = length(local.name) <= 64
      error_message = "Role name \"${local.name}\" is longer than 64 characters. Set name to a shorter one."
    }
  }
}

data "aws_iam_policy_document" "bedrock" {
  statement {
    sid    = "InvokeModels"
    effect = "Allow"
    actions = [
      "bedrock:InvokeModel",
      "bedrock:InvokeModelWithResponseStream",
    ]
    resources = local.bedrock_model_arns
  }
}

resource "aws_iam_role_policy" "bedrock" {
  count = var.bedrock_model_access ? 1 : 0

  name   = "bedrock-invoke-models"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.bedrock.json
}

resource "aws_iam_role_policy" "this" {
  for_each = var.inline_policies

  name   = each.key
  role   = aws_iam_role.this.id
  policy = each.value
}

resource "aws_iam_role_policy_attachment" "this" {
  for_each = var.managed_policy_arns

  role       = aws_iam_role.this.name
  policy_arn = each.value
}
