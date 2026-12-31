locals {
  # The Gatus workflow reads these, so CI needs no 1Password access.
  github_actions_secrets = merge(
    {
      CLOUDFLARE_ACCESS_CLIENT_ID     = cloudflare_zero_trust_access_service_token.fly.client_id
      CLOUDFLARE_ACCESS_CLIENT_SECRET = cloudflare_zero_trust_access_service_token.fly.client_secret
      FLY_API_TOKEN                   = data.onepassword_item.fly.password
      RESEND_API_KEY                  = resend_api_key.fly.token
      TAILSCALE_OAUTH_CLIENT_SECRET   = tailscale_oauth_client.fly.key
    },
    # An empty field gets no secret, which switches Gatus to email alerts.
    {
      for name, value in {
        PUSHOVER_APPLICATION_TOKEN = data.onepassword_item.pushover.password
        PUSHOVER_USER_KEY          = data.onepassword_item.pushover.username
      } : name => value
      if nonsensitive(value != null && value != "")
    },
  )
}

# Kubelab holds the same credentials, readable only by jobs on its `main` branch.
resource "github_actions_environment_secret" "gatus" {
  for_each = local.github_actions_secrets

  environment = github_repository_environment.gatus.environment
  repository  = github_repository_environment.gatus.repository
  secret_name = each.key
  value       = each.value
}

resource "github_actions_secret" "gatus" {
  for_each = local.github_actions_secrets

  repository  = "homelab"
  secret_name = each.key
  value       = each.value
}

resource "github_repository_environment" "gatus" {
  environment = "gatus"
  repository  = "kubelab"

  deployment_branch_policy {
    custom_branch_policies = true
    protected_branches     = false
  }
}

resource "github_repository_environment_deployment_policy" "gatus" {
  branch_pattern = "main"
  environment    = github_repository_environment.gatus.environment
  repository     = github_repository_environment.gatus.repository
}
