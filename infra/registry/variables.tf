variable "name" {
  description = "Prefix for resource names."
  type        = string
  default     = "speedtest"
}

variable "region" {
  description = "AWS Region of the registry."
  type        = string
  default     = "us-east-1"
}

variable "aws_account_id" {
  description = "The 12-digit AWS account this may be applied to."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Give the 12-digit AWS account id."
  }
}
