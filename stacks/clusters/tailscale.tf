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
          "svc:${machine_name}" => {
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

  tailscale_external_ingress_configs = {
    for name, cluster in local.clusters : name => jsonencode({
      Services = {
        "svc:${cluster.tailscale_ingress_service}-external" = {
          TCP = local.tailscale_cluster_ingress_forwards[name]
        }
      }
    })
  }

  tailscale_ipv4_cidr = "100.64.0.0/10"
}
