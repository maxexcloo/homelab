# scripts/read_inventory.sh derives machine names, URLs and defaults into
# inventory.json; read them from there instead of deriving them again here.
locals {
  access              = yamldecode(file("${path.module}/data/access.yaml"))
  domains             = yamldecode(file("${path.module}/data/domains.yaml")).domains
  inventory           = jsondecode(file("${path.module}/inventory.json"))
  machines_by_network = yamldecode(file("${path.module}/data/machines.yaml")).machines
  networks            = yamldecode(file("${path.module}/data/networks.yaml")).networks
  provider_settings   = yamldecode(file("${path.module}/data/providers.yaml"))
  storage             = yamldecode(file("${path.module}/data/storage.yaml")).truenas
  versions            = yamldecode(file("${path.module}/data/versions.yaml"))

  clusters = {
    for name, cluster in yamldecode(file("${path.module}/data/clusters.yaml")).clusters : name => merge(cluster, {
      kubernetes_version = local.versions.kubernetes
      talos_version      = local.versions.talos
    })
  }

  machine_clusters = merge([
    for cluster_name, cluster in local.clusters : {
      for node_name in keys(cluster.nodes) : node_name => cluster_name
    }
  ]...)

  machine_fqdns = { for name, machine in local.inventory.machines : name => machine.fqdn }

  machine_interface_assignments = flatten([
    for machine_name, machine in local.machines : [
      for interface_index, interface in try(machine.interfaces, []) : {
        address   = try(interface.disabled, false) ? null : try(interface.address, null)
        bridge    = try(interface.bridge, null)
        local_dns = try(interface.local_dns, true)
        mac       = lower(interface.mac_address)
        machine   = machine_name
        name      = try(interface.name, null)
        primary   = interface_index == 0
      }
    ]
  ])

  machine_locations = { for name, machine in local.inventory.machines : name => machine.location }

  machine_login_titles = {
    for name, machine in local.inventory.machines : name => machine.login_title
    if machine.login_title != null
  }

  machine_private_ipv4_addresses = {
    for name, machine in local.machines :
    name => try(machine.interfaces[0].address, machine.private_ipv4, null)
  }

  machine_public_fqdns = {
    for name, machine in local.inventory.machines : name => machine.public_fqdn
    if machine.public_fqdn != null
  }

  machine_services = local.inventory.services

  machine_tailscale_names = {
    for name, machine in local.inventory.machines : name => machine.location
    if machine.tailscale
  }

  machines = merge([
    for network, machines in local.machines_by_network : {
      for name, machine in machines : name => merge(
        { services = {} },
        machine,
        { for key in ["name", "network", "type"] : key => local.inventory.machines[name][key] },
        can(local.machine_clusters[name]) ? { cluster = local.machine_clusters[name] } : {},
      )
    }
  ]...)

  managed_comment    = "Homelab OpenTofu Managed"
  talos_dataset_root = yamldecode(file("${path.module}/data/clusters.yaml")).dataset_root
}
