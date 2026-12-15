variable "datahub_manager_role_arn" {
  description = "ARN of DataHub's data-agents manager role, as shown on DataHub's account linking page. It may assume the deployer role (with a tenant's external id) and invoke the universal runtime's stable and previous endpoints."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", var.datahub_manager_role_arn))
    error_message = "datahub_manager_role_arn must be an IAM role ARN, e.g. arn:aws:iam::123456789012:role/<name>."
  }
}

variable "tenants" {
  description = "DataHub tenants this install serves: tenant id => external id, both as shown on DataHub's account linking page. Each tenant's DataHub may assume the deployer role only with its own external id, and invoke the universal runtime only from a session tagged with its own tenant. Adding or removing a tenant updates the deployer role's trust and the invoke policies in place. May be empty: the foundation is then installed, but DataHub can neither assume the deployer role nor invoke the runtime until a tenant is added."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for t in keys(var.tenants) : can(regex("^[a-z0-9-]{1,63}$", t))])
    error_message = "tenants keys (tenant ids) must be 1-63 lowercase letters, digits or hyphens."
  }

  validation {
    # sts:ExternalId allows 2-1224 characters from this set.
    condition     = alltrue([for e in values(var.tenants) : length(e) >= 2 && length(e) <= 1224 && can(regex("^[\\w+=,.@:/-]+$", e))])
    error_message = "tenants values (external ids) must be 2-1224 characters of letters, digits and +=,.@:/-_."
  }

  # DataHub issues every account link an external id of its own, so a repeat is a
  # copy-paste mistake.
  validation {
    condition     = length(distinct(values(var.tenants))) == length(var.tenants)
    error_message = "tenants must not give two tenants the same external id."
  }
}

variable "external_id" {
  description = "Deprecated: use tenants. External ID of the one tenant this install serves, with tenant_id. Kept so installs from before tenants plan with no changes."
  type        = string
  default     = null

  validation {
    # sts:ExternalId allows 2-1224 characters from this set.
    condition     = var.external_id == null || try(length(var.external_id) >= 2 && length(var.external_id) <= 1224 && can(regex("^[\\w+=,.@:/-]+$", var.external_id)), false)
    error_message = "external_id must be 2-1224 characters of letters, digits and +=,.@:/-_."
  }
}

variable "tenant_id" {
  description = "Deprecated: use tenants. DataHub tenant this install serves, with external_id. Kept so installs from before tenants plan with no changes."
  type        = string
  default     = null

  validation {
    condition     = var.tenant_id == null || can(regex("^[a-z0-9-]{1,63}$", var.tenant_id))
    error_message = "tenant_id must be 1-63 lowercase letters, digits or hyphens."
  }
}

variable "base_image_uri" {
  description = "DataHub's base image for the universal runtime, by digest (<registry>.dkr.ecr.<region>.amazonaws.com/data-agents/universal@sha256:<digest>), as shown on DataHub's account linking page. Used only when the runtime is created: afterwards DataHub rolls the image through the deployer role, and the module ignores changes to this value (it never rolls the image back or forward). Leave null to install the foundation without the runtime (for example, before DataHub's image is available); setting it later creates the runtime, and unsetting it again deletes the runtime."
  type        = string
  default     = null

  validation {
    condition     = var.base_image_uri == null || can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/data-agents/universal@sha256:[0-9a-f]{64}$", var.base_image_uri))
    error_message = "base_image_uri must be a data-agents/universal image by digest: <account>.dkr.ecr.<region>.amazonaws.com/data-agents/universal@sha256:<64 hex>."
  }
}

variable "catalog_trust" {
  description = "Which catalog signing keys the universal runtime trusts (UNIVERSAL_AGENT_CATALOG_TRUST). Leave \"prod\": \"staging\" is for DataHub's own staging accounts, whose runtimes DataHub rolls onto its staging base image."
  type        = string
  default     = "prod"
  nullable    = false

  validation {
    condition     = contains(["prod", "staging"], var.catalog_trust)
    error_message = "catalog_trust must be \"prod\" or \"staging\"."
  }
}

variable "name_prefix" {
  description = "Prefix for everything the module creates. The runtime is named \"<prefix>_universal\"; IAM names and paths start with \"/<prefix>/<region>/\". Install once per account and region: one install serves every tenant in tenants."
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
  description = "Network mode of the universal runtime: PUBLIC, or VPC with vpc_config. This release supports PUBLIC only."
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

variable "agent_image_registry_account_id" {
  description = "DataHub's image registry account. The execution role and its boundary may pull its data-agents/universal image in this region. Change it only when DataHub asks; empty allows no cross-account pulls and needs base_image_uri unset."
  type        = string
  default     = "795586375822"
  nullable    = false

  validation {
    condition     = can(regex("^$|^[0-9]{12}$", var.agent_image_registry_account_id))
    error_message = "agent_image_registry_account_id must be a 12-digit AWS account id, or empty."
  }
}

variable "enable_transaction_search" {
  description = "Send X-Ray spans to CloudWatch Logs (Transaction Search) so AgentCore traces show in CloudWatch. One setting per account and region: leave false if something else already configures it. Turning it off again doesn't reset X-Ray; see the README's Uninstalling section."
  type        = bool
  default     = false
}

variable "transaction_search_indexing_percentage" {
  description = "Percentage of spans Transaction Search indexes, when enable_transaction_search is true."
  type        = number
  default     = 1

  validation {
    condition     = var.transaction_search_indexing_percentage >= 0 && var.transaction_search_indexing_percentage <= 100
    error_message = "transaction_search_indexing_percentage must be between 0 and 100."
  }
}

variable "tags" {
  description = "Tags for every resource the module creates, on top of the provider's default_tags. IAM accepts only letters, digits, spaces and _ . : / = + - @ in tag keys and values."
  type        = map(string)
  default     = {}

  validation {
    # dpa: keys carry the foundation's own markers, which DataHub reads.
    condition     = alltrue([for k in keys(var.tags) : !startswith(k, "dpa:")])
    error_message = "tags must not use keys starting with \"dpa:\"; the foundation sets those itself."
  }

  # IAM rejects other characters at apply time (a comma, for example); fail at plan.
  validation {
    condition     = alltrue([for k, v in var.tags : can(regex("^[\\p{L}\\p{Z}\\p{N}_.:/=+@-]*$", k)) && can(regex("^[\\p{L}\\p{Z}\\p{N}_.:/=+@-]*$", v))])
    error_message = "tags keys and values may only contain letters, digits, spaces and _ . : / = + - @ (IAM rejects anything else, such as a comma)."
  }
}

variable "timeouts" {
  description = "Create, update and delete timeouts for the universal runtime and its endpoints. A V2 runtime takes a few minutes to become ready; AgentCore's deletes may take much longer."
  type = object({
    create = optional(string, "60m")
    update = optional(string, "60m")
    delete = optional(string, "130m")
  })
  default = {}
}
