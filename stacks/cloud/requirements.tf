language {
  compatible_with {
    opentofu = ">= 1.12"
  }
}

terraform {
  required_providers {
    b2 = {
      source  = "backblaze/b2"
      version = "~> 0.15.0"
    }

    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.28"
    }

    controld = {
      source  = "baptistecdr/controld"
      version = "~> 0.0.7"
    }

    github = {
      source  = "integrations/github"
      version = "~> 6.13"
    }

    onepassword = {
      source  = "1Password/onepassword"
      version = "~> 3.3"
    }

    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }

    resend = {
      source  = "y0n0zawa/resend"
      version = "~> 1.0"
    }

    tailscale = {
      source  = "tailscale/tailscale"
      version = "~> 0.30.0"
    }
  }
}
