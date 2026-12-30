# scripts/read_inventory.sh derives machine names, URLs and defaults into
# inventory.json; read them from there instead of deriving them again here.
locals {
  root = "${path.module}/../.."

  access              = yamldecode(file("${local.root}/data/access.yaml"))
  cluster_settings    = yamldecode(file("${local.root}/data/clusters.yaml"))
  domains             = yamldecode(file("${local.root}/data/domains.yaml")).domains
  inventory           = jsondecode(file("${local.root}/inventory.json"))
  machines_by_network = yamldecode(file("${local.root}/data/machines.yaml")).machines
  networks            = yamldecode(file("${local.root}/data/networks.yaml")).networks
  provider_settings   = yamldecode(file("${local.root}/data/providers.yaml"))
  storage             = yamldecode(file("${local.root}/data/storage.yaml")).truenas
  versions            = yamldecode(file("${local.root}/data/versions.yaml"))

  clusters = {
    for name, cluster in local.cluster_settings.clusters : name => merge(cluster, {
      kubernetes_version = local.versions.kubernetes
      talos_version      = local.versions.talos
    })
  }

  dns_zones = [
    for file_path in fileset(local.root, "data/dns/*.yaml") : yamldecode(file("${local.root}/${file_path}"))
  ]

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
        disabled  = try(interface.disabled, false)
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

  managed_comment = "Homelab OpenTofu Managed"

  onepassword_password_policy = {
    length  = 32
    special = false
  }

  onepassword_vaults = merge(
    local.access.onepassword.vaults,
    {
      for name in keys(local.clusters) : "cluster/${name}" => "${local.access.onepassword.cluster_vault_prefix}${upper(name)}"
    },
  )

  resend_hosts = toset([
    for name, machine in local.machines : name
    if try(machine.smtp, null) == "resend"
  ])

  tailscale_machine_services = {
    for name, machine in local.machines : name => {
      cluster = machine.tailscale.service_cluster
      ports   = [for port in sort(distinct([for service in values(machine.services) : format("%05d", service.port)])) : tonumber(port)]
    }
    if can(machine.tailscale.service_cluster)
  }

  talos_cluster_api_addresses = {
    for name, cluster in local.clusters :
    name => try(local.talos_nodes[cluster.api_node].tailscale_address, local.talos_nodes[cluster.api_node].address)
  }

  talos_container_tailscale_state_directory = "/var/lib/tailscale"

  talos_dataset_root = local.cluster_settings.dataset_root

  talos_nodes = merge([
    for cluster_name, cluster in local.clusters : {
      for node_name, node in cluster.nodes : node_name => merge(node, {
        address               = try(node.address, local.machine_private_ipv4_addresses[node_name])
        cluster               = cluster_name
        configuration         = try(node.configuration, [])
        dedicated             = try(node.dedicated, null)
        install_disk_selector = try(node.install_disk_selector, null)
        sysctls               = try(node.sysctls, {})
        tailscale_tag         = node.configuration_delivery == "container" ? "tag:cluster-${cluster_name}" : "tag:${local.machines[node_name].type}"
        time_servers          = try(node.time_servers, [])
      })
    }
  ]...)

  truenas_talos_containers = {
    for name, node in local.talos_nodes : name => merge(node, node.container, {
      device_name = "${local.machine_locations[name]}-talos"
      image       = "ghcr.io/siderolabs/talos:${local.clusters[node.cluster].talos_version}"
      name        = name
      subnet_cidr = one([
        for subnet in try(local.networks[local.machines[name].network].subnets, {}) : subnet.cidr
        if cidrcontains(subnet.cidr, node.address)
      ])
    })
    if node.configuration_delivery == "container"
  }
}
