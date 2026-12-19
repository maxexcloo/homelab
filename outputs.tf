locals {
  host_network_files = {
    for name, machine in local.machines : name => {
      "/etc/NetworkManager/conf.d/90-disabled-interfaces.conf" = {
        content = join("", [
          for interface in machine.interfaces : "[device-${interface.name}]\nmatch-device=mac:${interface.mac_address}\nmanaged=0\n"
          if try(interface.disabled, false)
        ])
        mode = "0644"
      }
    }
    if can(machine.butane) && anytrue([for interface in try(machine.interfaces, []) : try(interface.disabled, false)])
  }
}

output "clusters" {
  description = "Talos Kubernetes cluster substrate configuration and endpoints."
  value = {
    for name, cluster in local.clusters : name => merge(
      {
        endpoint        = local.talos_cluster_endpoints[name]
        installer_image = data.talos_image_factory_urls.cluster[name].urls.installer
        schematic_id    = talos_image_factory_schematic.cluster[name].id
        nodes = {
          for node_name, node in local.talos_node_images : node_name => {
            installer_image = data.talos_image_factory_urls.node[node_name].urls.installer
            iso_url         = data.talos_image_factory_urls.node[node_name].urls.iso
            schematic_id    = talos_image_factory_schematic.node[node_name].id
          }
          if node.cluster == name
        }
      },
      can(cloudflare_zero_trust_tunnel_cloudflared.cluster[name]) ? {
        tunnel_id = cloudflare_zero_trust_tunnel_cloudflared.cluster[name].id
      } : {},
      data.talos_image_factory_urls.cluster[name].urls.iso != "" ? {
        iso_url = data.talos_image_factory_urls.cluster[name].urls.iso
      } : {},
      try(data.talos_image_factory_urls.cluster[name].urls.disk_image, "") != "" ? {
        disk_image_url = data.talos_image_factory_urls.cluster[name].urls.disk_image
      } : {},
    )
  }
}

output "github_identity" {
  description = "GitHub Actions inputs for the Tailscale identity."
  sensitive   = true
  value = {
    audience  = tailscale_federated_identity.github.audience
    client_id = tailscale_federated_identity.github.id
  }
}

output "hosts" {
  description = "Generated files for host installs and `mise run sync:hosts`, by host."
  sensitive   = true
  value = {
    for name in setunion(keys(local.cloudflare_acme_files), keys(local.host_network_files)) : name => {
      files = merge(
        try(local.cloudflare_acme_files[name], {}),
        try(local.host_network_files[name], {}),
      )
    }
  }
}
