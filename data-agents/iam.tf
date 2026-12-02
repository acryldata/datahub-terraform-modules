locals {
  bedrock_models = [
    "arn:${local.partition}:bedrock:*::foundation-model/*",
    "arn:${local.partition}:bedrock:*:${local.account_id}:inference-profile/*",
    "arn:${local.partition}:bedrock:*:${local.account_id}:application-inference-profile/*",
  ]
  region_only = { StringEquals = { "aws:RequestedRegion" = local.region } }
  token_actions = [
    "bedrock-agentcore:GetWorkloadAccessToken",
    "bedrock-agentcore:GetWorkloadAccessTokenForJWT",
    "bedrock-agentcore:GetWorkloadAccessTokenForUserId",
    "bedrock-agentcore:GetResourceApiKey",
    "bedrock-agentcore:GetResourceOauth2Token",
  ]
  own_tenant = { StringEquals = { "aws:ResourceTag/dpa:tenant" = "$${aws:PrincipalTag/dpa:tenant}" } }

  # The most any agent execution role may ever do, including the universal
  # runtime's, whatever its own policy says. Memory and tokens are further limited
  # to the role's own dpa:tenant (ABAC).
  boundary_statements = concat(
    [
      {
        Sid      = "InvokeModels"
        Effect   = "Allow"
        Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
        Resource = local.bedrock_models
      },
      # Container-image agents only, and only from "<prefix>" repositories.
      {
        Sid      = "PullAgentImages"
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
        Resource = "arn:${local.partition}:ecr:${local.region}:${local.account_id}:repository/${local.p}*"
      },
    ],
    # DataHub's own images (the universal base image), only from its data-agents/*
    # repositories in this region.
    var.agent_image_registry_account_id == "" ? [] : [{
      Sid      = "PullDataHubAgentImages"
      Effect   = "Allow"
      Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
      Resource = "arn:${local.partition}:ecr:${local.region}:${var.agent_image_registry_account_id}:repository/data-agents/*"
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
        Action   = ["sts:AssumeRole", "sts:TagSession"]
        Resource = "${local.iam_prefix}:role${local.iam_path}run-as/*"
      },
      # Tenant isolation (ABAC): an agent role reaches workload identities,
      # credential providers and memories only when their dpa:tenant tag matches its
      # own. The shared directory and token vault carry no tags, so they're allowed
      # separately.
      {
        Sid    = "SharedIdentityContainers"
        Effect = "Allow"
        Action = local.token_actions
        Resource = [
          "${local.agentcore_arn}:workload-identity-directory/default",
          "${local.agentcore_arn}:token-vault/default",
        ]
      },
      {
        Sid    = "OwnTenantTokens"
        Effect = "Allow"
        Action = local.token_actions
        Resource = [
          "${local.agentcore_arn}:workload-identity-directory/default/workload-identity/${local.p}_*",
          "${local.agentcore_arn}:token-vault/default/apikeycredentialprovider/${local.p}_*",
          "${local.agentcore_arn}:token-vault/default/oauth2credentialprovider/${local.p}_*",
        ]
        Condition = local.own_tenant
      },
      {
        Sid    = "AgentMemory"
        Effect = "Allow"
        Action = [
          "bedrock-agentcore:CreateEvent",
          "bedrock-agentcore:GetEvent",
          "bedrock-agentcore:ListEvents",
          "bedrock-agentcore:DeleteEvent",
          "bedrock-agentcore:ListActors",
          "bedrock-agentcore:ListSessions",
          "bedrock-agentcore:GetMemoryRecord",
          "bedrock-agentcore:ListMemoryRecords",
          "bedrock-agentcore:RetrieveMemoryRecords",
          "bedrock-agentcore:BatchCreateMemoryRecords",
          "bedrock-agentcore:BatchUpdateMemoryRecords",
          "bedrock-agentcore:BatchDeleteMemoryRecords",
          "bedrock-agentcore:DeleteMemoryRecord",
        ]
        Resource  = "${local.agentcore_arn}:memory/${local.p}_*"
        Condition = local.own_tenant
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
      Action   = ["sts:AssumeRole", "sts:TagSession"]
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
  # boundary limits what the execution role can pull to DataHub's data-agents/*
  # repositories.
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
  deployer_trust_statements = [
    # The tenant tag ties each manager session to one account link: a session for
    # another tenant can't assume this role even with the external id.
    {
      Sid       = "AssumeWithExternalId"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${local.manager_account_id}:root" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = {
          "sts:ExternalId"          = var.external_id
          "aws:PrincipalTag/tenant" = var.tenant_id
        }
        ArnLike = { "aws:PrincipalArn" = var.datahub_manager_role_arn }
      }
    },
    # The manager's sessions carry cluster and tenant tags; transitive ones carry
    # on into the deployer session.
    {
      Sid       = "AcceptSessionTags"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${local.manager_account_id}:root" }
      Action    = "sts:TagSession"
      Condition = { ArnLike = { "aws:PrincipalArn" = var.datahub_manager_role_arn } }
    },
  ]
}

resource "aws_iam_policy" "agent_exec_boundary" {
  name        = "${local.iam_name}-agent-exec-boundary"
  path        = local.iam_path
  description = "Permission boundary for data plane agent execution roles."
  policy      = jsonencode({ Version = "2012-10-17", Statement = local.boundary_statements })
  tags        = local.tags
}

# Shared role AgentCore Memory uses for long-term extraction strategies.
resource "aws_iam_role" "memory_exec" {
  name                 = "${local.iam_name}-memory-exec"
  path                 = local.iam_path
  description          = "AgentCore Memory execution role for data plane agents."
  max_session_duration = 3600
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "bedrock-agentcore.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account_id }
        ArnLike      = { "aws:SourceArn" = "${local.agentcore_arn}:*" }
      }
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy" "memory_exec" {
  name = "invoke-models"
  role = aws_iam_role.memory_exec.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
      Resource = slice(local.bedrock_models, 0, 2)
    }]
  })
}

# The universal runtime's execution role. Every catalog agent runs under it, capped
# by the agent boundary. Per-agent credentials come from run-as roles it assumes.
resource "aws_iam_role" "universal_exec" {
  count = local.runtime ? 1 : 0

  name                 = "${local.iam_name}-universal-exec"
  path                 = local.iam_path
  description          = "Execution role of the DataHub universal agent runtime."
  max_session_duration = 3600
  permissions_boundary = aws_iam_policy.agent_exec_boundary.arn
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
  assume_role_policy   = jsonencode({ Version = "2012-10-17", Statement = local.deployer_trust_statements })
  tags = merge(
    local.tags,
    { "dpa:foundation-version" = local.template_version },
    local.runtime ? { "dpa:universal-runtime-id" = aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_id } : {},
  )
}

# Module-wide input checks that need more than one variable.
resource "terraform_data" "checks" {
  lifecycle {
    precondition {
      condition     = !local.vpc || try(length(var.vpc_config.subnet_ids) > 0 && length(var.vpc_config.security_group_ids) > 0, false)
      error_message = "network_mode = \"VPC\" needs vpc_config with at least one subnet and one security group."
    }
    # Template version 3 creates a PUBLIC runtime only; the module matches it.
    precondition {
      condition     = !local.vpc
      error_message = "This release supports network_mode = \"PUBLIC\" only, like the quick-create template. VPC mode needs a later release."
    }
  }
}

resource "aws_iam_role_policy_attachment" "deployer" {
  role       = aws_iam_role.deployer.name
  policy_arn = aws_iam_policy.deployer.arn
}
