language {
  compatible_with {
    opentofu = ">= 1.12"
  }
}

terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.28"
    }

    oci = {
      source  = "oracle/oci"
      version = "~> 10.0"
    }

    onepassword = {
      source  = "1Password/onepassword"
      version = "~> 3.3"
    }

    talos = {
      source  = "siderolabs/talos"
      version = "~> 0.12.0"
    }
  }
}
