data "tailscale_devices" "all" {}

locals {
  tailscale_cluster_ingress_forwards = {
    for name, cluster in local.clusters : name => {
      for port in [80, 443] : tostring(port) => {
        ProxyProtocol = 2
        TCPForward    = "${cluster.tailscale_ingress_target}:${port}"
      }
    }
  }

  # Each internal node's Tailscale serves the cluster's ingress Service and any machine Services assigned to it.
  tailscale_cluster_serve_configs = {
    for name, cluster in local.clusters : name => jsonencode({
      Services = merge(
        {
          "svc:${cluster.tailscale_ingress_service}" = {
            TCP = local.tailscale_cluster_ingress_forwards[name]
          }
        },
        {
          for machine_name, service in local.tailscale_machine_services :
          tailscale_service.machine[machine_name].name => {
            TCP = {
              for port in service.ports : tostring(port) => {
                TCPForward = "${local.machine_private_ipv4_addresses[machine_name]}:${port}"
              }
            }
          }
          if service.cluster == name
        },
      )
    })
  }

  tailscale_device_addresses = {
    for hostname, device in local.tailscale_devices : hostname => {
      ipv4 = try(
        one([for address in device.addresses : address if can(cidrnetmask("${address}/32"))]),
        null,
      )
      ipv6 = try(
        one([for address in device.addresses : address if startswith(address, "fd7a:")]),
        null,
      )
    }
  }

  # Keep the most recently seen device when duplicate hostnames exist.
  tailscale_devices = {
    for name, devices in local.tailscale_devices_by_name :
    name => one([
      for device in devices : device
      if "${device.last_seen}|${device.id}" == reverse(sort([for candidate in devices : "${candidate.last_seen}|${candidate.id}"]))[0]
    ])
  }

  tailscale_devices_by_name = {
    for device in data.tailscale_devices.all.devices :
    regex("^[^.]+", device.name) => device...
  }

  tailscale_external_ingress_configs = {
    for name in keys(local.clusters) : name => jsonencode({
      Services = {
        (tailscale_service.external_ingress[name].name) = {
          TCP = local.tailscale_cluster_ingress_forwards[name]
        }
      }
    })
  }

  tailscale_ipset_machines = toset([
    for name in keys(local.tailscale_monitoring_machine_ports) : name
    if local.machines[name].type == "workstation"
  ])

  tailscale_ipv4_cidr = "100.64.0.0/10"

  tailscale_key_machines = {
    for name, machine in local.machines : name => machine
    if can(local.machine_tailscale_names[name]) && machine.type != null
  }

  tailscale_machine_services = {
    for name, machine in local.machines : name => {
      cluster = machine.tailscale.service_cluster
      ports   = [for port in sort(distinct([for service in values(machine.services) : format("%05d", service.port)])) : tonumber(port)]
    }
    if can(machine.tailscale.service_cluster)
  }

  # Gatus pings managed machines and probes their monitored or certificate-bearing services.
  tailscale_monitoring_machine_ports = {
    for name, machine in local.machines : name => [
      for port in sort(distinct([
        for service in values(local.machine_services) : format("%05d", service.port)
        if service.machine == name && (
          service.hostnames[0] == local.machine_fqdns[name] ||
          try(service.dns_tailscale, false) ||
          (try(service.dns_record, false) && !try(service.dns_lan, false))
        )
      ])) : tonumber(port)
    ]
    if machine.type != null && can(local.machine_tailscale_names[name])
  }

  tailscale_monitoring_sources = ["tag:cluster-monitoring", "tag:monitoring", "tag:vm"]

  tailscale_monitoring_types = toset([
    for name in keys(local.tailscale_monitoring_machine_ports) : local.machines[name].type
    if local.machines[name].type != "workstation"
  ])

  tailscale_policy = {
    autoApprovers = {
      exitNode = local.access.tailscale.auto_approvers.exit_node
      routes   = local.access.tailscale.auto_approvers.routes
      services = {
        for name in keys(local.clusters) : "tag:cluster-${name}" => distinct([
          for node in values(local.talos_nodes) : node.tailscale_tag if node.cluster == name
        ])
      }
    }

    grants = concat(
      [
        for grant in local.access.tailscale.grants : merge(
          { for key, value in grant : key => value if !contains(["cluster", "external"], key) },
          can(grant.cluster) ? {
            dst = [try(grant.external, false) ? tailscale_service.external_ingress[grant.cluster].name : tailscale_service.cluster_ingress[grant.cluster].name]
          } : {},
        )
      ],
      [
        for type in sort(tolist(local.tailscale_monitoring_types)) : {
          dst = ["tag:${type}"]
          ip = concat(["icmp:*"], [
            for port in sort(distinct(flatten([
              for name, ports in local.tailscale_monitoring_machine_ports :
              [for port in ports : format("%05d", port)]
              if local.machines[name].type == type
            ]))) : "tcp:${tonumber(port)}"
          ])
          src = local.tailscale_monitoring_sources
        }
      ],
      [
        for name in sort(tolist(local.tailscale_ipset_machines)) : {
          dst = ["ipset:${name}"]
          ip  = concat(["icmp:*"], [for port in local.tailscale_monitoring_machine_ports[name] : "tcp:${port}"])
          src = local.tailscale_monitoring_sources
        }
      ],
      [
        for name, service in local.tailscale_machine_services : {
          dst = [tailscale_service.machine[name].name]
          ip  = [for port in service.ports : "tcp:${port}"]
          src = local.tailscale_monitoring_sources
        }
        if try(local.machines[name].monitoring, true)
      ],
    )
    groups = local.access.tailscale.groups
    ipsets = {
      for name in local.tailscale_ipset_machines : "ipset:${name}" => [
        for family, address in try(local.tailscale_device_addresses[local.machine_tailscale_names[name]], {}) :
        "add ${address}/${family == "ipv4" ? 32 : 128}"
        if address != null
      ]
    }
    tagOwners = local.tailscale_tag_owners
  }

  tailscale_service_addresses = {
    for service in concat(values(tailscale_service.cluster_ingress), values(tailscale_service.external_ingress), values(tailscale_service.machine)) : service.name => {
      ipv4 = one([for address in service.addrs : address if can(cidrnetmask("${address}/32"))])
      ipv6 = one([for address in service.addrs : address if startswith(address, "fd7a:")])
    }
  }

  tailscale_tag_owners = merge(
    {
      for tag in local.access.tailscale.tags : tag => local.access.tailscale.default_tag_owners
    },
    {
      for name in keys(local.clusters) : "tag:cluster-${name}" => local.access.tailscale.default_tag_owners
    },
  )
}

resource "tailscale_acl" "default" {
  acl                        = jsonencode(local.tailscale_policy)
  overwrite_existing_content = false
  reset_acl_on_destroy       = false
}

resource "tailscale_dns_configuration" "default" {
  magic_dns          = true
  override_local_dns = true
  search_paths       = ["internal"]

  nameservers {
    address            = controld_device.default["tailscale"].resolvers.v6[0]
    use_with_exit_node = true
  }

  split_dns {
    domain = "internal"

    nameservers {
      address = "10.0.0.1"
    }
  }
}

resource "tailscale_oauth_client" "device_monitoring" {
  for_each = local.clusters

  description = "Kubelab ${each.key} Device Monitoring"
  scopes      = ["devices:core:read"]
}

resource "tailscale_oauth_client" "fly" {
  # Replace this client when changing tags; successful updates may not persist them.
  description = "Fly"
  scopes      = ["auth_keys"]
  tags        = ["tag:monitoring"]

  depends_on = [tailscale_acl.default]
}

resource "tailscale_oauth_client" "monitoring" {
  for_each = local.clusters

  # Replace this client when changing tags; successful updates may not persist them.
  description = "Kubelab ${each.key} Monitoring"
  scopes      = ["auth_keys"]
  tags        = ["tag:cluster-monitoring"]

  depends_on = [tailscale_acl.default]
}

resource "tailscale_service" "cluster_ingress" {
  for_each = local.clusters

  name  = "svc:${each.value.tailscale_ingress_service}"
  ports = ["tcp:80", "tcp:443"]
  tags  = ["tag:cluster-${each.key}"]
}

resource "tailscale_service" "external_ingress" {
  for_each = local.clusters

  name  = "svc:${each.value.tailscale_ingress_service}-external"
  ports = ["tcp:80", "tcp:443"]
  tags  = ["tag:cluster-${each.key}"]
}

resource "tailscale_service" "machine" {
  for_each = local.tailscale_machine_services

  name  = "svc:${each.key}"
  ports = [for port in each.value.ports : "tcp:${port}"]
  tags  = ["tag:cluster-${each.value.cluster}"]
}

resource "tailscale_tailnet_key" "server" {
  for_each = local.tailscale_key_machines

  description         = "Machine ${each.key} recovery bootstrap"
  preauthorized       = true
  recreate_if_invalid = "never"
  reusable            = false
  tags                = ["tag:${each.value.type}"]

  depends_on = [tailscale_acl.default]
}

resource "tailscale_tailnet_key" "sidestore_vpn" {
  for_each = local.clusters

  description         = "Kubelab ${each.key} SideStore VPN bootstrap"
  preauthorized       = true
  recreate_if_invalid = "never"
  reusable            = false
  tags                = ["tag:sidestore-vpn"]

  depends_on = [tailscale_acl.default]
}

resource "tailscale_tailnet_key" "talos_container" {
  for_each = local.truenas_talos_containers

  description         = "Talos container bootstrap"
  preauthorized       = true
  recreate_if_invalid = "never"
  reusable            = false
  tags                = [each.value.tailscale_tag]

  depends_on = [tailscale_acl.default]
}

resource "tailscale_tailnet_settings" "default" {
  acls_externally_managed_on                  = true
  devices_approval_on                         = false
  devices_auto_updates_on                     = true
  devices_key_duration_days                   = 180
  https_enabled                               = true
  users_approval_on                           = true
  users_role_allowed_to_join_external_tailnet = "admin"
}
