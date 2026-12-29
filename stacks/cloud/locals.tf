module "inventory" {
  source = "../../modules/inventory"
}

locals {
  access                         = module.inventory.access
  clusters                       = module.inventory.clusters
  dns_zones                      = module.inventory.dns_zones
  domains                        = module.inventory.domains
  machine_fqdns                  = module.inventory.machine_fqdns
  machine_login_titles           = module.inventory.machine_login_titles
  machine_private_ipv4_addresses = module.inventory.machine_private_ipv4_addresses
  machine_public_fqdns           = module.inventory.machine_public_fqdns
  machine_services               = module.inventory.machine_services
  machine_tailscale_names        = module.inventory.machine_tailscale_names
  machines                       = module.inventory.machines
  managed_comment                = module.inventory.managed_comment
  onepassword_password_policy    = module.inventory.onepassword_password_policy
  onepassword_vaults             = module.inventory.onepassword_vaults
  provider_settings              = module.inventory.provider_settings
  resend_hosts                   = module.inventory.resend_hosts
  tailscale_machine_services     = module.inventory.tailscale_machine_services
  talos_cluster_api_addresses    = module.inventory.talos_cluster_api_addresses
  talos_nodes                    = module.inventory.talos_nodes
  truenas_talos_containers       = module.inventory.truenas_talos_containers
}
