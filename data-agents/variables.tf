variable "datahub_manager_role_arn" {
  description = "ARN of DataHub's data-agents manager role, as shown on DataHub's account linking page. It may assume the deployer role (with external_id) and invoke the universal runtime's stable and previous endpoints."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", var.datahub_manager_role_arn))
    error_message = "datahub_manager_role_arn must be an IAM role ARN, e.g. arn:aws:iam::123456789012:role/<name>."
  }
}

variable "external_id" {
  description = "External ID DataHub presents when it assumes the deployer role, as shown on DataHub's account linking page. It identifies this account link (confused-deputy protection); it is not a secret and is visible in the role's trust policy."
  type        = string

  validation {
    # sts:ExternalId allows 2-1224 characters from this set.
    condition     = length(var.external_id) >= 2 && length(var.external_id) <= 1224 && can(regex("^[\\w+=,.@:/-]+$", var.external_id))
    error_message = "external_id must be 2-1224 characters of letters, digits and +=,.@:/-_."
  }
}

variable "tenant_id" {
  description = "DataHub tenant this account serves, as shown on DataHub's account linking page. DataHub may invoke the universal runtime only from a session tagged with this tenant."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]{1,63}$", var.tenant_id))
    error_message = "tenant_id must be 1-63 lowercase letters, digits or hyphens."
  }
}

variable "base_image_uri" {
  description = "DataHub's base image for the universal runtime, by digest (<registry>.dkr.ecr.<region>.amazonaws.com/dpa/universal@sha256:<digest>), as shown on DataHub's account linking page. Used only when the runtime is created: afterwards DataHub rolls the image through the deployer role. Change it only when DataHub asks, because an update with an older digest rolls the runtime back."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/dpa/universal@sha256:[0-9a-f]{64}$", var.base_image_uri))
    error_message = "base_image_uri must be a dpa/universal image by digest: <account>.dkr.ecr.<region>.amazonaws.com/dpa/universal@sha256:<64 hex>."
  }
}

variable "name_prefix" {
  description = "Prefix for everything the stack creates. The runtime is named \"<prefix>_universal\"; IAM names and paths start with \"/<prefix>/<region>/\". A second install in the same account and region needs another prefix."
  type        = string
  default     = "dpa"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", var.name_prefix))
    error_message = "name_prefix must be 2-10 lowercase letters or digits, starting with a letter."
  }
}

variable "region" {
  description = "Region to install into. Defaults to the provider's region. Install once per region; several regions can share one name_prefix."
  type        = string
  default     = null
}

variable "network_mode" {
  description = "Network mode of the universal runtime: PUBLIC, or VPC with vpc_config. Foundation template version 2 supports PUBLIC only."
  type        = string
  default     = "PUBLIC"

  validation {
    condition     = contains(["PUBLIC", "VPC"], var.network_mode)
    error_message = "network_mode must be \"PUBLIC\" or \"VPC\"."
  }
}

variable "vpc_config" {
  description = "Subnets and security groups for the universal runtime when network_mode is VPC. The subnets need a route to the AWS APIs AgentCore uses (Bedrock, ECR, CloudWatch Logs, STS) and to your DataHub instance."
  type = object({
    subnet_ids         = list(string)
    security_group_ids = list(string)
  })
  default = null
}

variable "template_version" {
  description = "Version of DataHub's published foundation template to install. Bump it only when DataHub announces a new version; each version is an immutable file."
  type        = string
  default     = "2"

  validation {
    condition     = can(regex("^[0-9]+$", var.template_version))
    error_message = "template_version must be a whole number, e.g. \"2\"."
  }
}

variable "template_url" {
  description = "Override the template URL, e.g. to install from a copy in your own bucket. Leave null to use DataHub's published template at template_version."
  type        = string
  default     = null
}

variable "stack_name" {
  description = "Name of the CloudFormation stack. Defaults to \"<name_prefix>-agentcore-foundation\"."
  type        = string
  default     = null
}

variable "cloudformation_role_arn" {
  description = "Optional IAM role CloudFormation uses to create the stack's resources. Leave null to use the caller's credentials."
  type        = string
  default     = null
}

variable "agent_image_registry_account_id" {
  description = "DataHub's image registry account. Leave null to use the template's default; change it only when DataHub asks."
  type        = string
  default     = null

  validation {
    condition     = var.agent_image_registry_account_id == null || can(regex("^[0-9]{12}$", var.agent_image_registry_account_id))
    error_message = "agent_image_registry_account_id must be a 12-digit AWS account id."
  }
}

variable "enable_transaction_search" {
  description = "Send X-Ray spans to CloudWatch Logs (Transaction Search) so AgentCore traces show in CloudWatch. One setting per account and region: leave false if something else already configures it."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags for the stack. CloudFormation propagates them to the resources it creates."
  type        = map(string)
  default     = {}

  validation {
    # dpa: keys carry the foundation's own markers and tenant isolation (ABAC).
    condition     = alltrue([for k in keys(var.tags) : !startswith(k, "dpa:")])
    error_message = "tags must not use keys starting with \"dpa:\"; the foundation sets those itself."
  }
}

variable "timeouts" {
  description = "Create, update and delete timeouts for the stack. Creating the runtime and its endpoints takes about 10 minutes."
  type = object({
    create = optional(string, "60m")
    update = optional(string, "60m")
    delete = optional(string, "60m")
  })
  default = {}
}
