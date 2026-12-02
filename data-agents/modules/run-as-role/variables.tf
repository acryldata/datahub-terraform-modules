variable "agent_key" {
  description = "Key of the DataHub agent that may use this role, as shown in the agent's settings in DataHub. Only runtime sessions of this agent (session ids \"<agent_key>.<id>\") can assume the role."
  type        = string

  validation {
    # No IAM wildcards (* ?) and no dots, so "<agent_key>.*" can't match another agent's sessions.
    condition     = can(regex("^[A-Za-z0-9_-]{1,63}$", var.agent_key))
    error_message = "agent_key must be 1-63 letters, digits, underscores or hyphens."
  }
}

variable "universal_exec_role_arn" {
  description = "ARN of the universal runtime's execution role: the data-agents module's universal_exec_role_arn output."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/[a-z][a-z0-9]{1,9}/[a-z0-9-]+/[^/]+$", var.universal_exec_role_arn))
    error_message = "universal_exec_role_arn must be the foundation's universal execution role, arn:aws:iam::<account>:role/<prefix>/<region>/<name>. The data-agents module's output is null until base_image_uri is set."
  }
}

variable "name" {
  description = "Name of the role. Defaults to \"<prefix>-<region>-run-as-<agent_key>\". IAM role names are unique per account and at most 64 characters."
  type        = string
  default     = null
}

variable "inline_policies" {
  description = "Inline permissions policies for what this agent may do as this role, e.g. read one S3 bucket: a map of policy name to policy JSON. Keys must be known at plan time; values may come from resources created in the same apply."
  type        = map(string)
  default     = {}

  validation {
    condition     = !contains(keys(var.inline_policies), "bedrock-invoke-models")
    error_message = "inline_policies must not use the name \"bedrock-invoke-models\"; the module uses it for the Bedrock policy (bedrock_model_access)."
  }
}

variable "bedrock_model_access" {
  description = "Allow the role to invoke Bedrock models (bedrock:InvokeModel and bedrock:InvokeModelWithResponseStream on bedrock_model_arns). The agent's model calls run as this role, so turn it off only if you grant model access another way, e.g. in managed_policy_arns."
  type        = bool
  default     = true
  nullable    = false
}

variable "bedrock_model_arns" {
  description = "Model ARNs the role may invoke: the inference profiles and foundation models the agent uses. Defaults to any foundation model in any region plus this account's inference profiles and application inference profiles, the same as the universal execution role. A cross-region inference profile needs its foundation models in every region it routes to (use a * region)."
  type        = list(string)
  default     = null

  validation {
    condition     = var.bedrock_model_arns == null || try(length(var.bedrock_model_arns) > 0 && alltrue([for a in var.bedrock_model_arns : can(regex("^arn:aws[a-z-]*:bedrock:", a))]), false)
    error_message = "bedrock_model_arns must be a non-empty list of Bedrock ARNs (arn:aws:bedrock:...), or null for the default."
  }
}

variable "managed_policy_arns" {
  description = "Managed policies to attach to the role: a map of any static key to policy ARN. Keys must be known at plan time; values may come from resources created in the same apply."
  type        = map(string)
  default     = {}
}

variable "permissions_boundary_arn" {
  description = "Optional permissions boundary of your own for the role. Don't use the foundation's agent boundary: it allows no access to your data, so it would cancel what the role is for."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags for the role."
  type        = map(string)
  default     = {}
}
