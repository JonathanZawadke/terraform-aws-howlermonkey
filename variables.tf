variable "name_prefix" {
  description = "Prefix for all resource names, allows several stacks in one account."
  type        = string
  default     = "howlermonkey"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.name_prefix))
    error_message = "Use 2 to 31 lowercase letters, digits or dashes, starting with a letter."
  }
}

variable "operator_email" {
  description = "Receives self-monitoring alarms (lambda errors, failed paging workflows, api 5xx). Confirm the SNS subscription mail after apply."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.operator_email))
    error_message = "operator_email must be an email address."
  }
}

variable "allowed_account_ids" {
  description = "AWS accounts whose SNS topics may send alarms to the webhook. Empty means only the account this stack runs in."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.allowed_account_ids : can(regex("^[0-9]{12}$", id))])
    error_message = "Each entry must be a 12 digit AWS account id."
  }
}

variable "fcm_service_account_parameter" {
  description = "Name of the SSM SecureString parameter that holds the Firebase service account JSON (created manually, never in tofu state)."
  type        = string
  default     = "/howlermonkey/fcm-service-account"
}

variable "push_relay_url" {
  description = "Base URL of a push relay (https://<id>.execute-api.<region>.amazonaws.com/<stage>). Requests are signed with the lambda role, no key needed. null (default) sends pushes directly to FCM with the service account from fcm_service_account_parameter."
  type        = string
  default     = null

  validation {
    condition     = var.push_relay_url == null || can(regex("^https://[a-z0-9]+\\.execute-api\\.[a-z0-9-]+\\.amazonaws\\.com/[A-Za-z0-9_-]+/?$", var.push_relay_url))
    error_message = "push_relay_url must look like https://<id>.execute-api.<region>.amazonaws.com/<stage>."
  }
}

variable "fcm_parameter_kms_key_arn" {
  description = "Customer managed KMS key of the SSM parameter with the FCM service account. Leave null for the default aws/ssm key."
  type        = string
  default     = null
}

variable "escalation_seconds" {
  description = "An incident that nobody accepted within this time alerts the whole team."
  type        = number
  default     = 600
}

variable "page_interval_seconds" {
  description = "Time between repeated alerts while an incident is open."
  type        = number
  default     = 120

  validation {
    condition     = var.page_interval_seconds >= 30
    error_message = "page_interval_seconds must be at least 30."
  }
}

variable "paging_cap_hours" {
  description = "Paging stops after this many hours and the incident is marked unanswered."
  type        = number
  default     = 24
}

variable "incident_retention_days" {
  description = "Incidents are deleted (dynamodb ttl) after this many days."
  type        = number
  default     = 30
}

variable "log_retention_days" {
  description = "Retention of all CloudWatch log groups of the stack."
  type        = number
  default     = 30
}

variable "api_throttle_rate" {
  description = "Steady state requests per second for the whole HTTP API."
  type        = number
  default     = 20
}

variable "api_throttle_burst" {
  description = "Burst requests for the whole HTTP API."
  type        = number
  default     = 40
}

variable "lambda_runtime" {
  description = "Node.js Lambda runtime."
  type        = string
  default     = "nodejs24.x"
}

variable "deletion_protection" {
  description = "Protect the DynamoDB table against deletion. Recommended for production stacks."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Additional tags for all taggable resources of the module."
  type        = map(string)
  default     = {}
}
