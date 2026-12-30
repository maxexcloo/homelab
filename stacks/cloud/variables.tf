variable "control_d_api_key" {
  description = "Control D API key supplied by the `OpenTofu: Homelab` 1Password item."
  sensitive   = true
  type        = string
}

variable "github_token" {
  description = "GitHub token supplied by the `OpenTofu: Homelab` 1Password item, with Secrets write on this repository."
  sensitive   = true
  type        = string

  # The provider would otherwise fall back to the GitHub CLI's login.
  validation {
    condition     = var.github_token != ""
    error_message = "Fill in github_token on the `OpenTofu: Homelab` 1Password item."
  }
}
