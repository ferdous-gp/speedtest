variable "name" {
  description = "Prefix for resource names."
  type        = string
  default     = "speedtest"
}

variable "region" {
  description = "AWS Region of the server."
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

variable "alert_email" {
  description = "Who receives alarm and budget emails."
  type        = string

  validation {
    condition     = can(regex("^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$", var.alert_email))
    error_message = "Give one email address."
  }
}

# Set from versions.env by scripts/deploy.sh.

variable "ami_id" {
  description = "Amazon Linux 2023 ARM image. Pinned, because looking up the newest one could replace the server without warning."
  type        = string

  validation {
    condition     = can(regex("^ami-[0-9a-f]{8,17}$", var.ami_id))
    error_message = "Set SERVER_AMI_ID in versions.env to an image id such as ami-0123456789abcdef0."
  }
}

variable "server_os_release" {
  description = "Amazon Linux package release that packages are installed from."
  type        = string
}

variable "server_docker_package" {
  description = "Exact Docker package."
  type        = string
}

variable "server_compose_version" {
  description = "Exact Docker Compose plugin release."
  type        = string
}

variable "server_compose_sha256" {
  description = "Checksum of the Docker Compose plugin."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{64}$", var.server_compose_sha256))
    error_message = "Give the SHA-256 checksum, 64 hexadecimal characters."
  }
}

# The release that should be running.

variable "release_id" {
  description = "Git commit the images were built from."
  type        = string

  validation {
    condition     = can(regex("^[0-9A-Za-z._-]{1,64}$", var.release_id))
    error_message = "Use letters, numbers, dots, dashes and underscores only."
  }
}

variable "nginx_image" {
  description = "nginx image, by digest."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9.:/_-]+@sha256:[0-9a-f]{64}$", var.nginx_image))
    error_message = "Name the image by digest: repository@sha256:..."
  }
}

variable "librespeed_image" {
  description = "LibreSpeed image, by digest."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9.:/_-]+@sha256:[0-9a-f]{64}$", var.librespeed_image))
    error_message = "Name the image by digest: repository@sha256:..."
  }
}

variable "tags" {
  description = "Labels on every resource. Empty only for the emulator, which cannot show an alarm that has tags."
  type        = map(string)
  default = {
    Project   = "speedtest"
    ManagedBy = "terraform"
  }
}

variable "enable_budget" {
  description = "Creates the monthly budget and its stop action. Off only for the emulator, which does not support AWS Budgets."
  type        = bool
  default     = true
}
