variable "name" {
  type        = string
  description = "Function name. Also names the log group, the `<name>.zip` artifact in the code bucket, and the IAM role and policy prefixes, so it must match the `project` the deploy workflow is called with."
}

variable "description" {
  type        = string
  description = "Lambda function description."
}

variable "github_repository" {
  type        = string
  description = "`owner/repo` whose workflows may assume the deploy role."

  validation {
    condition     = can(regex("^[^/]+/[^/]+$", var.github_repository))
    error_message = "github_repository must be of the form owner/repo."
  }
}

variable "deploy_branch" {
  type        = string
  default     = "main"
  description = "The only branch whose workflows may assume the deploy role."
}

variable "regional" {
  type        = bool
  default     = false
  description = "Append `.<region>` to IAM role and policy names. IAM is global, so a function deployed to several regions needs this to keep its roles apart; it must match the deploy workflow's `regional` input."
}

variable "timeout" {
  type        = number
  description = "Function timeout, in seconds."
}

variable "memory_size" {
  type        = number
  default     = 128
  description = "Function memory, in MB. CPU is allocated in proportion to it."
}

variable "environment" {
  type        = map(string)
  default     = {}
  description = "Environment variables for the function."
}

variable "runtime" {
  type        = string
  default     = "provided.al2023"
  description = "Lambda runtime."
}

variable "handler" {
  type        = string
  default     = "ignored"
  description = "Lambda handler. Custom (`provided.*`) runtimes don't read it, but the API requires a value."
}

variable "architectures" {
  type        = list(string)
  default     = ["arm64"]
  description = "Instruction set architectures."
}

variable "log_retention_days" {
  type        = number
  default     = 7
  description = "CloudWatch Logs retention for the function's log group."
}

variable "alarm_topic_name" {
  type        = string
  default     = "alarms"
  nullable    = true
  description = "Name of an existing SNS topic, in the function's region, that the errors alarm notifies. The AmazonWebServices repo creates `alarms` in each region that hosts functions. Null disables the alarm."
}
