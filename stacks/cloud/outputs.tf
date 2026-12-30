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
    if can(machine.sync) && anytrue([for interface in try(machine.interfaces, []) : try(interface.disabled, false)])
  }
}

output "cloudflare_tunnel_ids" {
  description = "Cloudflare Tunnel IDs by consumer, read by the clusters stack."
  value       = { for name, tunnel in cloudflare_zero_trust_tunnel_cloudflared.cluster : name => tunnel.id }
}

output "cloudflare_zone_ids" {
  description = "Cloudflare zone IDs by domain, read by the clusters stack."
  value       = { for name, zone in data.cloudflare_zone.configured : name => zone.zone_id }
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

output "resend_host_key_ids" {
  description = "Resend API key IDs by host, read by the lan stack."
  value       = { for name, key in resend_api_key.host : name => key.id }
}

output "resend_host_tokens" {
  description = "Resend API keys by host, read by the lan stack."
  sensitive   = true
  value       = { for name, key in resend_api_key.host : name => key.token }
}

output "tailscale_node_auth_keys" {
  description = "Tailscale bootstrap keys by Talos node, read by the clusters stack."
  sensitive   = true
  value = {
    for name, node in local.talos_nodes : name => (
      node.configuration_delivery == "container" ? tailscale_tailnet_key.talos_container[name].key : tailscale_tailnet_key.server[name].key
    )
  }
}

output "tailscale_node_ipv4_addresses" {
  description = "Tailscale IPv4 addresses of joined Talos nodes, read by the clusters stack."
  value = {
    for name, node in local.talos_nodes : name => local.tailscale_device_addresses[local.machine_tailscale_names[name]].ipv4
    # A container node shares its machine name with the TrueNAS host, whose address this would be.
    if node.configuration_delivery != "container" && try(local.tailscale_device_addresses[local.machine_tailscale_names[name]].ipv4, null) != null
  }
}
