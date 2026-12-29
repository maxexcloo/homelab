module "inventory" {
  source = "../../modules/inventory"
}

locals {
  access                                    = module.inventory.access
  clusters                                  = module.inventory.clusters
  domains                                   = module.inventory.domains
  machine_private_ipv4_addresses            = module.inventory.machine_private_ipv4_addresses
  machine_public_fqdns                      = module.inventory.machine_public_fqdns
  machine_tailscale_names                   = module.inventory.machine_tailscale_names
  machines                                  = module.inventory.machines
  managed_comment                           = module.inventory.managed_comment
  networks                                  = module.inventory.networks
  onepassword_vaults                        = module.inventory.onepassword_vaults
  tailscale_machine_services                = module.inventory.tailscale_machine_services
  talos_cluster_api_addresses               = module.inventory.talos_cluster_api_addresses
  talos_container_tailscale_state_directory = module.inventory.talos_container_tailscale_state_directory
  talos_dataset_root                        = module.inventory.talos_dataset_root
  talos_nodes                               = module.inventory.talos_nodes
  truenas_talos_containers                  = module.inventory.truenas_talos_containers
  versions                                  = module.inventory.versions
}
