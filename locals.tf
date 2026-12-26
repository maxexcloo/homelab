locals {
  access              = yamldecode(file("${path.module}/data/access.yaml"))
  domains             = yamldecode(file("${path.module}/data/domains.yaml")).domains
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

  machine_fqdns = {
    for name, machine in local.machines :
    name => "${name}.${machine.network}.${local.domains.infrastructure}"
  }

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

  machine_locations = {
    for name, machine in local.machines :
    name => machine.type == null ? name : "${machine.network}-${name}"
  }

  machine_login_titles = {
    for name, machine in local.machines :
    name => "${title(machine.type)}: ${local.machine_fqdns[name]}"
    if machine.type != null
  }

  machine_private_ipv4_addresses = {
    for name, machine in local.machines :
    name => try(machine.interfaces[0].address, machine.private_ipv4, null)
  }

  machine_public_fqdns = {
    for name, machine in local.machines :
    name => "public.${local.machine_fqdns[name]}"
    if try(machine.public_ipv4, null) != null || try(machine.public_ipv6, null) != null || try(machine.oci.assign_public_ip, false)
  }

  machine_service_hostnames = merge([
    for machine_name, machine in local.machines : {
      for service_name, service in machine.services : "${machine_name}/${service_name}" => try(
        service.hostname,
        try(service.dns_record, false) ? "${service_name}.${local.machine_fqdns[machine_name]}" : local.machine_fqdns[machine_name],
      )
    }
  ]...)

  machine_services = merge([
    for machine_name, machine in local.machines : {
      for service_name, service in machine.services : "${machine_name}/${service_name}" => merge(
        service,
        {
          hostnames  = [local.machine_service_hostnames["${machine_name}/${service_name}"]]
          machine    = machine_name
          monitoring = try(service.monitoring, false)
          url        = "${service.scheme}://${local.machine_service_hostnames["${machine_name}/${service_name}"]}${contains(["http:80", "https:443"], "${service.scheme}:${service.port}") ? "" : ":${service.port}"}${try(service.path, "")}"
        },
        try(service.dns_record, false) ? { hostname = local.machine_service_hostnames["${machine_name}/${service_name}"] } : {},
      )
    }
  ]...)

  machine_tailscale_names = {
    for name, machine in local.machines :
    name => local.machine_locations[name]
    if try(machine.tailscale.enabled, true)
  }

  machines = merge([
    for network, machines in local.machines_by_network : {
      for name, machine in machines : name => merge({ name = title(name), services = {}, type = null }, machine, { network = network }, can(local.machine_clusters[name]) ? { cluster = local.machine_clusters[name] } : {})
    }
  ]...)

  managed_comment    = "Homelab OpenTofu Managed"
  talos_dataset_root = yamldecode(file("${path.module}/data/clusters.yaml")).dataset_root
}

# scripts/read_inventory.sh derives these without OpenTofu.
check "inventory" {
  assert {
    condition = jsonencode({
      fqdns        = local.machine_fqdns
      public_fqdns = local.machine_public_fqdns
      services     = local.machine_services
      }) == jsonencode({
      fqdns        = { for name, machine in jsondecode(file("${path.module}/inventory.json")).machines : name => machine.fqdn }
      public_fqdns = { for name, machine in jsondecode(file("${path.module}/inventory.json")).machines : name => machine.public_fqdn if machine.public_fqdn != null }
      services     = jsondecode(file("${path.module}/inventory.json")).services
    })
    error_message = "inventory.json does not match locals.tf; run `mise run check`."
  }
}
