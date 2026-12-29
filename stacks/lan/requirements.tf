language {
  compatible_with {
    opentofu = ">= 1.12"
  }
}

terraform {
  required_providers {
    onepassword = {
      source  = "1Password/onepassword"
      version = "~> 3.3"
    }

    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }

    truenas = {
      source  = "truenas/truenas"
      version = "~> 1.12.0"
    }

    unifi = {
      source  = "ubiquiti-community/unifi"
      version = "~> 0.70.0"
    }
  }
}
