variable "account_id" {
  description = "Cloudflare account ID."
  type        = string
}

variable "github_token" {
  description = "GitHub token that can write this repository's environment secrets."
  type        = string
  sensitive   = true

  validation {
    condition     = var.github_token != ""
    error_message = "TERRAFORM_GITHUB_TOKEN is unset in this run's environment."
  }
}

variable "github_owner" {
  description = "GitHub account that owns github_repository."
  type        = string
}

variable "github_repository" {
  description = "Repository whose environment holds the secrets."
  type        = string
}

variable "github_environment" {
  description = "GitHub environment the secrets are written into, the one Deploy renderverse runs in."
  type        = string
}
