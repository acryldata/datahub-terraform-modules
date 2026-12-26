variable "datahub" {
  description = "Acryl Executor configuration"
  type = object({
    # The container image
    image     = optional(string, "795586375822.dkr.ecr.us-west-2.amazonaws.com/datahub-executor")
    image_tag = optional(string, "v2.5.3-cloud")
    # Acryl DataHub URL: The URL for your DataHub instance, e.g. <your-company>.acryl.io/gms
    url = string

    # Unique Executor Pool Id. Warning - do not change this without consulting with your Acryl rep
    executor_pool_id = optional(string, "remote")

    # This variable is DEPRECATED. Use executor_pool_id instead.
    executor_id = optional(string, "remote")

    # The channel/queue the executor pool listens on.
    channel = optional(string, "SQS")

    # Number of ingestion jobs a single Remote Executor instance can run in parallel
    executor_ingestions_workers = optional(number, 4)
    # Number of monitor jobs a single Remote Executor instance can run in parallel
    executor_monitors_workers = optional(number, 10)
    # Ingestion signal poll interval in seconds
    executor_ingestions_poll_interval         = optional(number, 2)
    executor_ingestions_print_subprocess_logs = optional(bool, true)
    # Send the detailed status (work intake, task slots, running tasks) with each heartbeat, and
    # the runtime report (resources, settings, environment). Both show on the Executors page.
    # Set false to turn either off; older executor images ignore them.
    executor_reporting_status_details_enabled  = optional(bool, true)
    executor_reporting_runtime_details_enabled = optional(bool, true)

    # Observe/Assertion/Monitor feature flags consumed by the executor worker's monitor-training
    # and assertion-evaluation paths. Defaults mirror the platform (datahub-helm-fork) and the
    # application-code defaults so remote executors behave identically.
    # use_observe_models / use_inference_v2 are no-ops on slim images without the datahub_observe package.
    # smart_freshness_query_gating skips the source freshness query while the learned update
    # interval proves the table is still fresh; set false to query on every cron firing.
    executor_online_smart_assertions_enabled      = optional(bool, true)
    executor_smart_freshness_query_gating_enabled = optional(bool, true)
    executor_use_observe_models                   = optional(bool, true)
    executor_use_inference_v2                     = optional(bool, false)
    # Emit delta-space prediction bounds. Set false for workers not yet on delta-aware code.
    executor_enable_delta_bounds = optional(bool, true)
    # Allow stored-procedure CALL statements in custom SQL assertions (off by default).
    executor_allow_call_statements = optional(bool, false)
    # Quote column identifiers in generated Snowflake assertion queries.
    executor_snowflake_quote_columns = optional(bool, false)
    # Per-platform statement timeouts (seconds) for assertion/monitor queries.
    executor_snowflake_timeout  = optional(number, 600)
    executor_bigquery_timeout   = optional(number, 600)
    executor_redshift_timeout   = optional(number, 600)
    executor_databricks_timeout = optional(number, 600)
    # uv link mode for building ingestion venvs. "hardlink" (default) shares package bytes with the
    # uv cache (no per-venv copy / ephemeral spike); needs the venv dir and cache on the same
    # filesystem. Falls back to "copy" automatically where hardlinks aren't possible.
    executor_uv_link_mode = optional(string, "hardlink")
  })

  validation {
    condition     = contains(["SQS", "KAFKA"], var.datahub.channel)
    error_message = "datahub.channel must be either \"SQS\" or \"KAFKA\"."
  }
}

variable "cluster_name" {
  description = "Name of the cluster (up to 255 letters, numbers, hyphens, and underscores)"
  type        = string
  default     = ""
}

variable "cluster_configuration" {
  description = "The execute command configuration for the cluster"
  type        = any
  default     = {}
}

variable "create_tasks_iam_role" {
  description = "Determines whether the ECS tasks IAM role should be created"
  type        = bool
  default     = true
}

variable "tasks_iam_role_arn" {
  description = "Existing IAM role ARN"
  type        = string
  default     = null
}

variable "tasks_iam_role_name" {
  description = "Name to use on IAM role created"
  type        = string
  default     = null
}

variable "tasks_iam_role_policies" {
  description = "Map of IAM role policy ARNs to attach to the IAM role"
  type        = map(string)
  default     = {}
}

variable "create_task_exec_iam_role" {
  description = "Determines whether the ECS task definition IAM role should be created"
  type        = bool
  default     = false
}

variable "task_exec_iam_role_name" {
  description = "Name to use on IAM role created"
  type        = string
  default     = null
}

variable "create_task_exec_policy" {
  description = "Determines whether the ECS task definition IAM policy should be created. This includes permissions included in AmazonECSTaskExecutionRolePolicy as well as access to secrets and SSM parameters"
  type        = bool
  default     = true
}

variable "task_exec_iam_role_policies" {
  description = "Map of IAM role policy ARNs to attach to the IAM role"
  type        = map(string)
  default     = {}
}

variable "task_exec_ssm_param_arns" {
  description = "List of SSM parameter ARNs the task execution role will be permitted to get/read"
  type        = list(string)
  default     = []
}

variable "task_exec_secret_arns" {
  description = "List of SecretsManager secret ARNs the task execution role will be permitted to get/read"
  type        = list(string)
  default     = []
}

variable "service_name" {
  description = "Name of the service (up to 255 letters, numbers, hyphens, and underscores)"
  type        = string
  default     = "dh-remote-executor"
}

variable "cpu" {
  description = "Number of cpu units used by the task"
  type        = number
  default     = 1024
}

variable "memory" {
  description = "Amount (in MiB) of memory used by the task"
  type        = number
  default     = 2048
}

variable "network_mode" {
  description = "Docker networking mode to use for the containers in the task"
  type        = string
  default     = "awsvpc"
}

variable "security_group_ids" {
  description = "List of security groups to associate with the task"
  type        = list(string)
  default     = []
}

variable "security_group_rules" {
  description = "Security group rules to add to the security group created"
  type        = any
  default     = {}
}

variable "subnet_ids" {
  description = "List of subnets to associate with the task"
  type        = list(string)
  default     = []
}

variable "assign_public_ip" {
  description = "Assign a public IP address to the ENI"
  type        = bool
  default     = true
}

variable "propagate_tags" {
  description = "Whether to propagate the tags from the task definition or the service to the tasks. The valid values are SERVICE and TASK_DEFINITION"
  type        = string
  default     = "NONE"

  validation {
    condition     = contains(["SERVICE", "TASK_DEFINITION", "NONE"], upper(var.propagate_tags))
    error_message = "propagate_tags must be one of SERVICE, TASK_DEFINITION, or NONE."
  }
}

variable "enable_cloudwatch_logging" {
  description = "Determines whether CloudWatch logging is configured for the container definition"
  type        = bool
  default     = true
}

variable "create_cloudwatch_log_group" {
  description = "Determines whether a log group is created by this module. If not, AWS will automatically create one if logging is enabled"
  type        = bool
  default     = true
}

variable "log_configuration" {
  description = "The log configuration for the container"
  type        = any
  default     = {}
}

variable "secrets" {
  description = "The secrets to pass to the container. For more information, see [Specifying Sensitive Data](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/specifying-sensitive-data.html) in the Amazon Elastic Container Service Developer Guide"
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default = []
}

variable "environment" {
  description = "The environment variables to pass to the container"
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}

variable "desired_count" {
  description = "Number of instances of the task definition to place and keep running"
  type        = number
  default     = 1
}

variable "enable_execute_command" {
  description = "Specifies whether to enable Amazon ECS Exec for the tasks within the service. Always off when readonly_root_filesystem is true (ECS Exec does not support a read-only root filesystem)"
  type        = bool
  default     = true
}

variable "readonly_root_filesystem" {
  description = "Run the executor with a read-only root filesystem. Adds a writable /tmp volume on the task's ephemeral storage, sets HOME=/tmp and UV_CACHE_DIR=/tmp/uv-cache unless set in environment, and turns ECS Exec off"
  type        = bool
  default     = false
}

variable "requires_compatibilities" {
  description = "Set of launch types required by the task"
  type        = list(string)
  default     = ["FARGATE"]
}

variable "ephemeral_storage" {
  description = "The amount of ephemeral storage (in GiB) to allocate to the task. Fargate default is 20 GiB; valid range is 21–200 GiB. Increase this if you see '[Errno 28] No space left on device' errors during large ingestions (e.g. Snowflake)."
  type = object({
    size_in_gib = number
  })
  default = null
}

variable "tags" {
  description = "A map of tags to add to all resources"
  type        = map(string)
  default     = {}
}
