locals {
  bedrock_models = [
    "arn:${local.partition}:bedrock:*::foundation-model/*",
    "arn:${local.partition}:bedrock:*:${local.account_id}:inference-profile/*",
    "arn:${local.partition}:bedrock:*:${local.account_id}:application-inference-profile/*",
  ]
  region_only = { StringEquals = { "aws:RequestedRegion" = local.region } }

  # The most the universal runtime's execution role may ever do, whatever its own
  # policy says: the same actions, on the same or wider resources.
  boundary_statements = concat(
    [
      {
        Sid      = "InvokeModels"
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = local.bedrock_models
      },
    ],
    # DataHub's universal base image, only from its registry in this region.
    var.agent_image_registry_account_id == "" ? [] : [{
      Sid      = "PullDataHubAgentImages"
      Effect   = "Allow"
      Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
      Resource = "arn:${local.partition}:ecr:${local.region}:${var.agent_image_registry_account_id}:repository/data-agents/universal"
    }],
    [
      {
        Sid       = "EcrLogin"
        Effect    = "Allow"
        Action    = "ecr:GetAuthorizationToken"
        Resource  = "*"
        Condition = local.region_only
      },
      {
        Sid      = "RuntimeLogGroups"
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:DescribeLogStreams"]
        Resource = "${local.logs_arn}:log-group:/aws/bedrock-agentcore/runtimes/*"
      },
      # DescribeLogGroups has no resource type, so it only matches "*".
      {
        Sid       = "DescribeLogGroups"
        Effect    = "Allow"
        Action    = "logs:DescribeLogGroups"
        Resource  = "*"
        Condition = local.region_only
      },
      {
        Sid      = "RuntimeLogStreams"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${local.logs_arn}:log-group:/aws/bedrock-agentcore/runtimes/*:log-stream:*"
      },
      {
        Sid       = "Traces"
        Effect    = "Allow"
        Action    = ["xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets"]
        Resource  = "*"
        Condition = local.region_only
      },
      {
        Sid      = "Metrics"
        Effect   = "Allow"
        Action   = "cloudwatch:PutMetricData"
        Resource = "*"
        Condition = { StringEquals = {
          "aws:RequestedRegion"  = local.region
          "cloudwatch:namespace" = "bedrock-agentcore"
        } }
      },
      # Per-agent credentials: the universal runtime assumes the agent's run-as role.
      {
        Sid      = "AssumeRunAsRoles"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = "${local.iam_prefix}:role${local.iam_path}run-as/*"
      },
    ],
  )

  universal_exec_statements = [
    # AgentCore pulls the image with this role, on create, on every update and
    # when it refreshes the image.
    {
      Sid      = "PullBaseImage"
      Effect   = "Allow"
      Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
      Resource = "arn:${local.partition}:ecr:${local.region}:${var.agent_image_registry_account_id}:repository/data-agents/universal"
    },
    {
      Sid      = "EcrLogin"
      Effect   = "Allow"
      Action   = "ecr:GetAuthorizationToken"
      Resource = "*"
    },
    {
      Sid      = "RuntimeLogGroup"
      Effect   = "Allow"
      Action   = ["logs:CreateLogGroup", "logs:DescribeLogStreams"]
      Resource = "${local.logs_arn}:log-group:/aws/bedrock-agentcore/runtimes/${local.p}_universal-*"
    },
    {
      Sid      = "DescribeLogGroups"
      Effect   = "Allow"
      Action   = "logs:DescribeLogGroups"
      Resource = "*"
    },
    {
      Sid      = "RuntimeLogStreams"
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${local.logs_arn}:log-group:/aws/bedrock-agentcore/runtimes/${local.p}_universal-*:log-stream:*"
    },
    {
      Sid      = "Traces"
      Effect   = "Allow"
      Action   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets"]
      Resource = "*"
    },
    {
      Sid       = "Metrics"
      Effect    = "Allow"
      Action    = "cloudwatch:PutMetricData"
      Resource  = "*"
      Condition = { StringEquals = { "cloudwatch:namespace" = "bedrock-agentcore" } }
    },
    {
      Sid      = "InvokeModels"
      Effect   = "Allow"
      Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
      Resource = local.bedrock_models
    },
    {
      Sid      = "AssumeRunAsRoles"
      Effect   = "Allow"
      Action   = "sts:AssumeRole"
      Resource = "${local.iam_prefix}:role${local.iam_path}run-as/*"
    },
  ]

  deployer_actions = [
    "bedrock-agentcore:UpdateAgentRuntime",
    "bedrock-agentcore:GetAgentRuntime",
    "bedrock-agentcore:UpdateAgentRuntimeEndpoint",
    "bedrock-agentcore:GetAgentRuntimeEndpoint",
  ]

  # Everything DataHub may do in this account: roll the universal runtime's image
  # and move its endpoints, pass its one execution role, and read the deployer
  # role's own tags. UpdateAgentRuntime has no condition key for the image; the
  # boundary limits what the execution role can pull to DataHub's
  # data-agents/universal repository.
  deployer_statements = [
    {
      Sid    = "RollBaseImage"
      Effect = "Allow"
      Action = local.deployer_actions
      Resource = [
        "${local.agentcore_arn}:runtime/${local.p}_universal-*",
        "${local.agentcore_arn}:runtime/${local.p}_universal-*/runtime-endpoint/*",
      ]
    },
    {
      Sid       = "PassOnlyTheUniversalRole"
      Effect    = "Allow"
      Action    = "iam:PassRole"
      Resource  = local.universal_exec_role_arn
      Condition = { StringEquals = { "iam:PassedToService" = "bedrock-agentcore.amazonaws.com" } }
    },
    # The foundation version and the universal runtime id are tags on this role.
    {
      Sid      = "ReadOwnVersion"
      Effect   = "Allow"
      Action   = "iam:GetRole"
      Resource = local.deployer_role_arn
    },
    {
      Sid       = "NothingElse"
      Effect    = "Deny"
      NotAction = concat(local.deployer_actions, ["iam:PassRole", "iam:GetRole", "sts:GetCallerIdentity"])
      Resource  = "*"
    },
  ]

  # Trust the DataHub account and match the role by aws:PrincipalArn. Naming the
  # role directly as the principal would pin its unique ID, so the trust would
  # silently break if DataHub ever recreated that role.
  # One statement per tenant pairs its external id with its tenant tag, so a
  # session for one tenant can't assume this role with another tenant's external
  # id. One tenant keeps the Sid installs from before tenants have.
  deployer_trust_statements = concat(
    [for i, t in local.tenant_ids : {
      Sid       = length(local.tenant_ids) == 1 ? "AssumeWithExternalId" : "AssumeWithExternalId${i + 1}"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${local.manager_account_id}:root" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "sts:ExternalId"          = local.tenants[t]
          "aws:PrincipalTag/tenant" = t
        }
        ArnLike = { "aws:PrincipalArn" = var.datahub_manager_role_arn }
      }
    }],
    # The manager's sessions carry cluster and tenant tags; transitive ones carry
    # on into the deployer session.
    [{
      Sid       = "AcceptSessionTags"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${local.manager_account_id}:root" }
      Action    = "sts:TagSession"
      Condition = { ArnLike = { "aws:PrincipalArn" = var.datahub_manager_role_arn } }
    }],
  )

  deployer_trust_policy = jsonencode({ Version = "2012-10-17", Statement = local.deployer_trust_statements })
}

# Only with the runtime: it caps the universal execution role and nothing else.
resource "aws_iam_policy" "agent_exec_boundary" {
  count = local.runtime ? 1 : 0

  name        = "${local.iam_name}-agent-exec-boundary"
  path        = local.iam_path
  description = "Permissions boundary for the DataHub universal runtime's execution role."
  policy      = jsonencode({ Version = "2012-10-17", Statement = local.boundary_statements })
  tags        = local.tags
}

# The universal runtime's execution role. Every catalog agent runs under it, capped
# by the agent boundary. Per-agent credentials come from run-as roles it assumes.
resource "aws_iam_role" "universal_exec" {
  count = local.runtime ? 1 : 0

  name                 = "${local.iam_name}-universal-exec"
  path                 = local.iam_path
  description          = "Execution role of the DataHub universal agent runtime."
  max_session_duration = 3600
  permissions_boundary = aws_iam_policy.agent_exec_boundary[0].arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock-agentcore.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account_id }
        ArnLike      = { "aws:SourceArn" = "${local.agentcore_arn}:runtime/${local.p}_universal-*" }
      }
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy" "universal_exec" {
  count = local.runtime ? 1 : 0

  name   = "universal-runtime"
  role   = aws_iam_role.universal_exec[0].id
  policy = jsonencode({ Version = "2012-10-17", Statement = local.universal_exec_statements })
}

resource "aws_iam_policy" "deployer" {
  name        = "${local.iam_name}-agent-deployer"
  path        = local.iam_path
  description = "Roll the DataHub universal runtime's image, and nothing else."
  policy      = jsonencode({ Version = "2012-10-17", Statement = local.deployer_statements })
  tags        = local.tags
}

# The role DataHub's manager role assumes (with external_id and its session tags).
# DataHub reads its tags with iam:GetRole: the deployer can't list runtimes.
resource "aws_iam_role" "deployer" {
  name        = "${local.iam_name}-deployer"
  path        = local.iam_path
  description = "Assumed by DataHub to roll the universal agent runtime's image."
  # A chained session (manager role, then this role) lasts at most one hour.
  max_session_duration = 3600
  assume_role_policy   = local.deployer_trust_policy
  tags = merge(
    local.tags,
    { "dpa:foundation-version" = local.foundation_version },
    local.runtime ? { "dpa:universal-runtime-id" = aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_id } : {},
  )

  lifecycle {
    # IAM's role trust policy quota is 2048 characters by default and at most 4096
    # (a Service Quotas increase); each tenant adds about 330.
    precondition {
      condition     = length(local.deployer_trust_policy) <= 4096
      error_message = "The deployer role's trust policy would be ${length(local.deployer_trust_policy)} characters, over IAM's 4096 maximum: too many tenants for one install."
    }
  }
}

# Module-wide input checks that need more than one variable.
resource "terraform_data" "checks" {
  lifecycle {
    precondition {
      condition     = !local.vpc || try(length(var.vpc_config.subnet_ids) > 0 && length(var.vpc_config.security_group_ids) > 0, false)
      error_message = "network_mode = \"VPC\" needs vpc_config with at least one subnet and one security group."
    }
    precondition {
      condition     = (var.tenant_id == null) == (var.external_id == null)
      error_message = "tenant_id and external_id go together; prefer tenants."
    }
    precondition {
      condition     = var.tenant_id == null || !contains(keys(var.tenants), coalesce(var.tenant_id, "-"))
      error_message = "tenant_id is also a key of tenants: list it in tenants only."
    }
    # Foundation version 3 creates a PUBLIC runtime only.
    precondition {
      condition     = !local.vpc
      error_message = "This release supports network_mode = \"PUBLIC\" only. VPC mode needs a later release."
    }
  }
}

resource "aws_iam_role_policy_attachment" "deployer" {
  role       = aws_iam_role.deployer.name
  policy_arn = aws_iam_policy.deployer.arn
}
