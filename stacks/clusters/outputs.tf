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
      can(data.terraform_remote_state.cloud.outputs.cloudflare_tunnel_ids[name]) ? {
        tunnel_id = data.terraform_remote_state.cloud.outputs.cloudflare_tunnel_ids[name]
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
