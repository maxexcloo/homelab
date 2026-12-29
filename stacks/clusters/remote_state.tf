data "terraform_remote_state" "cloud" {
  backend = "gcs"

  config = {
    bucket = "homelab-opentofu"
    prefix = "homelab/cloud"
  }
}

data "terraform_remote_state" "lan" {
  backend = "gcs"

  config = {
    bucket = "homelab-opentofu"
    prefix = "homelab/lan"
  }
}
