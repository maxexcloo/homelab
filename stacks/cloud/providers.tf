provider "controld" {
  api_token = var.control_d_api_key
}

provider "github" {
  owner = "maxexcloo"
  token = var.github_token
}

# Reads OP_CONNECT_HOST and OP_CONNECT_TOKEN for the machine's own Connect server.
provider "onepassword" {}
