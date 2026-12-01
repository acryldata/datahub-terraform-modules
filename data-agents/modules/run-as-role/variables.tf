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
    error_message = "universal_exec_role_arn must be the foundation's universal execution role, arn:aws:iam::<account>:role/<prefix>/<region>/<name>."
  }
}

variable "name" {
  description = "Name of the role. Defaults to \"<prefix>-<region>-<agent_key>\". IAM role names are unique per account and at most 64 characters."
  type        = string
  default     = null
}

variable "policy_json" {
  description = "Inline permissions policy (JSON) for what this agent may do as this role, e.g. read one S3 bucket. Leave null to attach only managed policies."
  type        = string
  default     = null
}

variable "policy_arns" {
  description = "Managed policy ARNs to attach to the role."
  type        = list(string)
  default     = []
}

variable "permissions_boundary_arn" {
  description = "Optional permissions boundary for the role, e.g. the data-agents module's agent_exec_boundary_arn output or one of your own."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags for the role."
  type        = map(string)
  default     = {}
}
