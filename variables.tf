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

variable "secrets" {
  type        = set(string)
  default     = []
  description = "Environment-variable-style names of secrets the function reads from SSM Parameter Store at runtime. Each gets a SecureString parameter `/<name>/<SECRET>` that the execution role can read, and the function gets `<SECRET>_PARAMETER` set to that parameter's name. Terraform writes only a placeholder, so the real value never enters state; set it with `aws ssm put-parameter --overwrite`."

  validation {
    condition     = alltrue([for s in var.secrets : can(regex("^[A-Z][A-Z0-9_]*$", s))])
    error_message = "secrets must be upper-case environment variable names, such as API_KEY."
  }

  # The point of a secret is that its value stays out of the Lambda config and Terraform state.
  validation {
    condition     = length(setintersection(var.secrets, keys(var.environment))) == 0
    error_message = "A secret must not also be passed in environment, which would put its value back in the Lambda config and state."
  }

  # The module's `<SECRET>_PARAMETER` would silently replace a same-named
  # environment entry, and a secret with that name would read the parameter's
  # name as its own plaintext value.
  validation {
    condition     = length(setintersection([for s in var.secrets : "${s}_PARAMETER"], concat(keys(var.environment), tolist(var.secrets)))) == 0
    error_message = "<SECRET>_PARAMETER is set by the module, so it must not also be an environment key or another secret."
  }

  # SSM rejects parameter names that start with "aws" or "ssm", case-insensitively.
  validation {
    condition     = length(var.secrets) == 0 || !can(regex("^(?i)(aws|ssm)", var.name))
    error_message = "A function whose name starts with \"aws\" or \"ssm\" can't have secrets: SSM rejects parameter names under /aws or /ssm."
  }
}

variable "bedrock" {
  type        = bool
  default     = false
  description = "Whether the function calls Bedrock, using the account's shared model: the inference profile id in the `/bedrock/model-id` SSM parameter, read at plan time. Grants `bedrock:InvokeModel` (and its streaming variant) on it and its foundation model and sets `BEDROCK_MODEL_ID`, so the code and the policy can't disagree."
}

variable "bedrock_model_id" {
  type        = string
  default     = null
  description = "Bedrock inference profile id the function invokes, such as `us.anthropic.claude-haiku-4-5-20251001-v1:0`, in place of the shared one `bedrock` reads. Implies `bedrock`. Null for the shared model, or none."
}

variable "log_format" {
  type        = string
  default     = "JSON"
  description = "Lambda log format, `JSON` or `Text`. JSON also turns Lambda's own START/END/REPORT lines into JSON, and lets Lambda filter application lines by their `level`."

  validation {
    condition     = contains(["JSON", "Text"], var.log_format)
    error_message = "log_format must be JSON or Text."
  }
}

variable "application_log_level" {
  type        = string
  default     = "TRACE"
  description = "Lowest level of the function's own JSON log lines that Lambda keeps; ignored for Text logs. The default keeps every line, so the verbosity the code logs at (`jluszcz_rust_utils::lambda::run`'s, or `RUST_LOG`) decides. Lambda's own default would be INFO, silently dropping debug output."

  validation {
    condition     = contains(["TRACE", "DEBUG", "INFO", "WARN", "ERROR", "FATAL"], var.application_log_level)
    error_message = "application_log_level must be one of TRACE, DEBUG, INFO, WARN, ERROR or FATAL."
  }
}
