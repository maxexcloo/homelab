data "terraform_remote_state" "cloud" {
  backend = "gcs"

  config = {
    bucket = "homelab-opentofu"
    prefix = "homelab/cloud"
  }
}
