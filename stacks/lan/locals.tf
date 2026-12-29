module "inventory" {
  source = "../../modules/inventory"
}

locals {
  access                                    = module.inventory.access
  clusters                                  = module.inventory.clusters
  domains                                   = module.inventory.domains
  machine_clusters                          = module.inventory.machine_clusters
  machine_fqdns                             = module.inventory.machine_fqdns
  machine_interface_assignments             = module.inventory.machine_interface_assignments
  machine_locations                         = module.inventory.machine_locations
  machine_private_ipv4_addresses            = module.inventory.machine_private_ipv4_addresses
  machine_services                          = module.inventory.machine_services
  machines                                  = module.inventory.machines
  managed_comment                           = module.inventory.managed_comment
  networks                                  = module.inventory.networks
  onepassword_password_policy               = module.inventory.onepassword_password_policy
  onepassword_vaults                        = module.inventory.onepassword_vaults
  provider_settings                         = module.inventory.provider_settings
  resend_hosts                              = module.inventory.resend_hosts
  storage                                   = module.inventory.storage
  talos_container_tailscale_state_directory = module.inventory.talos_container_tailscale_state_directory
  talos_dataset_root                        = module.inventory.talos_dataset_root
  truenas_talos_containers                  = module.inventory.truenas_talos_containers
}
