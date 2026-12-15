# One runtime per account and region runs every catalog agent. Terraform creates it;
# afterwards DataHub rolls its image with UpdateAgentRuntime through the deployer
# role, so the image is ignored after create. CPU architecture isn't settable; the
# API defaults to ARM64, which the base image is built for.
resource "aws_bedrockagentcore_agent_runtime" "universal" {
  count = local.runtime ? 1 : 0

  region             = var.region
  agent_runtime_name = "${local.p}_universal"
  description        = "DataHub universal agent runtime. Runs every DataHub catalog agent."
  role_arn           = aws_iam_role.universal_exec[0].arn
  platform_version   = "V2"

  agent_runtime_artifact {
    container_configuration {
      container_uri = var.base_image_uri
    }
  }

  network_configuration {
    network_mode = "PUBLIC"
  }

  protocol_configuration {
    server_protocol = "HTTP"
  }

  lifecycle_configuration {
    idle_runtime_session_timeout = 900
    max_lifetime                 = 28800
  }

  # Nothing for prod, the runtime's default. DataHub's roller sends the runtime's
  # environment variables again with every roll, so a roll keeps them.
  environment_variables = var.catalog_trust == "staging" ? { UNIVERSAL_AGENT_CATALOG_TRUST = "staging" } : null

  tags = local.tags

  timeouts {
    create = var.timeouts.create
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  # The execution role needs its policy before AgentCore pulls the image.
  depends_on = [aws_iam_role_policy.universal_exec]

  lifecycle {
    # DataHub rolls the image after create.
    ignore_changes = [agent_runtime_artifact]

    precondition {
      condition     = var.agent_image_registry_account_id != ""
      error_message = "agent_image_registry_account_id is required when base_image_uri is set."
    }
    # The execution role and its boundary may pull only from DataHub's registry in
    # this region, so any other image would fail when AgentCore pulls it.
    precondition {
      condition     = startswith(var.base_image_uri, "${var.agent_image_registry_account_id}.dkr.ecr.${local.region}.amazonaws.com/")
      error_message = "base_image_uri must be in agent_image_registry_account_id's registry in the install region (${var.agent_image_registry_account_id}.dkr.ecr.${local.region}.amazonaws.com): the execution role may pull from nowhere else."
    }
  }
}

# DataHub always invokes "stable", never DEFAULT (which follows every update).
# "previous" keeps the last good version warm for an instant rollback. Both start at
# version 1, the one Terraform creates; DataHub moves them afterwards, so the version
# is ignored after create. Terraform creates them only once the runtime resource is
# complete, which the provider waits for (version 1 READY): AgentCore rejects an
# endpoint on a version that isn't READY yet.
# AgentCore takes one change to a runtime at a time ("being modified by another
# operation"), so previous is created after stable.
resource "aws_bedrockagentcore_agent_runtime_endpoint" "stable" {
  count = local.runtime ? 1 : 0

  region                = var.region
  agent_runtime_id      = aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_id
  agent_runtime_version = "1"
  name                  = "stable"
  description           = "The version DataHub invokes."
  tags                  = local.tags

  timeouts {
    create = var.timeouts.create
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  lifecycle {
    ignore_changes = [agent_runtime_version]
  }
}

resource "aws_bedrockagentcore_agent_runtime_endpoint" "previous" {
  count = local.runtime ? 1 : 0

  region                = var.region
  agent_runtime_id      = aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_id
  agent_runtime_version = "1"
  name                  = "previous"
  description           = "The last good version, kept warm for rollback."
  tags                  = local.tags

  timeouts {
    create = var.timeouts.create
    update = var.timeouts.update
    delete = var.timeouts.delete
  }

  lifecycle {
    ignore_changes = [agent_runtime_version]
  }

  depends_on = [aws_bedrockagentcore_agent_runtime_endpoint.stable]
}

# Invoking checks the resource policies of both the runtime and the endpoint, so all
# three carry the same grant: DataHub's manager role, from a session tagged with one
# of this install's tenants. The DEFAULT endpoint has no policy, so it can't be
# invoked from DataHub's account.
locals {
  invoke_targets = local.runtime ? {
    runtime  = aws_bedrockagentcore_agent_runtime.universal[0].agent_runtime_arn
    stable   = aws_bedrockagentcore_agent_runtime_endpoint.stable[0].agent_runtime_endpoint_arn
    previous = aws_bedrockagentcore_agent_runtime_endpoint.previous[0].agent_runtime_endpoint_arn
  } : {}

  # One tenant stays a plain string, as installs from before tenants have it. A
  # tuple index, since a conditional can't return a string on one side and a list
  # on the other.
  invoke_tenants = [try(local.tenant_ids[0], null), local.tenant_ids][length(local.tenant_ids) == 1 ? 0 : 1]
}

# With no tenants there are no policies, so nothing outside this account can invoke.
resource "aws_bedrockagentcore_resource_policy" "invoke" {
  for_each = local.runtime && length(local.tenant_ids) > 0 ? toset(["runtime", "stable", "previous"]) : toset([])

  region       = var.region
  resource_arn = local.invoke_targets[each.key]
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DataHubManagerInvokes"
      Effect    = "Allow"
      Principal = { AWS = "arn:${local.partition}:iam::${local.manager_account_id}:root" }
      Action    = ["bedrock-agentcore:InvokeAgentRuntime", "bedrock-agentcore:StopRuntimeSession"]
      Resource  = local.invoke_targets[each.key]
      Condition = {
        ArnLike      = { "aws:PrincipalArn" = var.datahub_manager_role_arn }
        StringEquals = { "aws:PrincipalTag/tenant" = local.invoke_tenants }
      }
    }]
  })

  # One change to the runtime at a time: the policies go on once both endpoints exist.
  depends_on = [aws_bedrockagentcore_agent_runtime_endpoint.previous]
}
