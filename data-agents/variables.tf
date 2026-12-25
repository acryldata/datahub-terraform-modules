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
  description = "Prefix for everything the module creates. The runtime is named \"<prefix>_universal\"; IAM names and paths start with \"/<prefix>/<region>/\". A second install in the same account and region needs another prefix."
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

variable "enable_sandbox" {
  description = "Create the sandbox where agents run code: a locked VPC (no DNS, no gateways, endpoints or peering, a security group without rules) and one AgentCore Code Interpreter in it, with no execution role. The universal runtime's execution role may then start, use and stop sessions of that interpreter only. Needs base_image_uri."
  type        = bool
  default     = false
  nullable    = false
}

variable "sandbox_vpc_cidr" {
  description = "IPv4 CIDR of the sandbox VPC, when enable_sandbox is true. Split in half between its two subnets. The VPC has no route out or in, so it may overlap your other networks."
  type        = string
  default     = "10.255.0.0/24"
  nullable    = false

  validation {
    condition     = can(cidrsubnet(var.sandbox_vpc_cidr, 1, 1)) && try(tonumber(split("/", var.sandbox_vpc_cidr)[1]) >= 16 && tonumber(split("/", var.sandbox_vpc_cidr)[1]) <= 27, false)
    error_message = "sandbox_vpc_cidr must be an IPv4 CIDR between /16 and /27."
  }
}

variable "sandbox_availability_zone_ids" {
  description = "The two Availability Zone IDs (such as usw2-az1, not zone names) for the sandbox subnets, when enable_sandbox is true. Leave null for the first two zones AgentCore supports in the region. Set it in a region the module doesn't know yet, or to choose other supported zones."
  type        = list(string)
  default     = null

  validation {
    condition     = var.sandbox_availability_zone_ids == null || try(length(var.sandbox_availability_zone_ids) == 2 && length(distinct(var.sandbox_availability_zone_ids)) == 2, false)
    error_message = "sandbox_availability_zone_ids must be two different Availability Zone IDs."
  }
}
