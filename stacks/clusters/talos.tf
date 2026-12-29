data "talos_client_configuration" "cluster" {
  for_each = local.clusters

  client_configuration = talos_machine_secrets.cluster[each.key].client_configuration
  cluster_name         = each.key

  endpoints = flatten([
    for node_name, node in each.value.nodes : local.talos_client_endpoints[node_name]
    if node.machine_type == "controlplane"
  ])

  nodes = flatten([
    for node_name, node in each.value.nodes : local.talos_client_endpoints[node_name]
  ])
}

data "talos_image_factory_urls" "cluster" {
  for_each = local.clusters

  architecture      = each.value.image.architecture
  disk_image_format = each.value.image.platform == "oracle" ? "qcow2" : null
  platform          = each.value.image.platform
  schematic_id      = talos_image_factory_schematic.cluster[each.key].id
  talos_version     = each.value.talos_version
}

data "talos_image_factory_urls" "node" {
  for_each = local.talos_node_images

  architecture  = each.value.image.architecture
  platform      = each.value.image.platform
  schematic_id  = talos_image_factory_schematic.node[each.key].id
  talos_version = local.clusters[each.value.cluster].talos_version
}

data "talos_machine_configuration" "container" {
  for_each = local.truenas_talos_containers

  cluster_endpoint   = local.talos_cluster_endpoints[each.value.cluster]
  cluster_name       = each.value.cluster
  kubernetes_version = local.clusters[each.value.cluster].kubernetes_version
  machine_secrets    = talos_machine_secrets.cluster[each.value.cluster].machine_secrets
  machine_type       = each.value.machine_type
  talos_version      = local.clusters[each.value.cluster].talos_version

  config_patches = concat(
    [yamlencode(local.talos_user_volume_local_path)],
    each.value.machine_type == "controlplane" ? [
      # Kubelab's etcd-backup CronJob takes snapshots through the Talos API.
      yamlencode({
        machine = {
          features = {
            kubernetesTalosAPIAccess = {
              allowedKubernetesNamespaces = ["etcd-backup"]
              allowedRoles                = ["os:etcd:backup"]
              enabled                     = true
            }
          }
        }
      }),
    ] : [],
    [
      # Standalone KubeletConfig does not expose extraMounts.
      yamlencode({ apiVersion = "v1alpha1", kind = "KubeletConfig", "$patch" = "delete" }),
      yamlencode(local.truenas_talos_container_kubelet_configurations[each.key]),
    ],
    [for document in concat(
      local.talos_machine_configuration_documents_common[each.key],
      local.talos_container_tailscale_documents[each.key],
      each.value.configuration,
    ) : yamlencode(document)],
  )
}

data "talos_machine_configuration" "node" {
  for_each = local.talos_nodes_installed

  cluster_endpoint   = local.talos_cluster_endpoints[each.value.cluster]
  cluster_name       = each.value.cluster
  kubernetes_version = local.clusters[each.value.cluster].kubernetes_version
  machine_secrets    = talos_machine_secrets.cluster[each.value.cluster].machine_secrets
  machine_type       = each.value.machine_type
  talos_version      = local.clusters[each.value.cluster].talos_version

  config_patches = [
    for document in local.talos_machine_configuration_documents[each.key] : yamlencode(document)
  ]
}

locals {
  talos_client_endpoints = {
    for name, node in local.talos_nodes : name => compact([
      try(node.tailscale_address, data.terraform_remote_state.cloud.outputs.tailscale_node_ipv4_addresses[name], null),
      node.address,
    ])
  }

  talos_cluster_authentication_configuration = {
    apiVersion = "v1alpha1"
    kind       = "KubeAuthenticationConfig"
    configuration = {
      anonymous = {
        enabled = true
        conditions = [
          { path = "/livez" },
          { path = "/readyz" },
          { path = "/healthz" },
        ]
      }
    }
  }

  talos_cluster_endpoints = {
    for name, cluster in local.clusters : name => "https://${local.talos_cluster_api_addresses[name]}:6443"
  }

  talos_container_tailscale_documents = {
    for name, container in local.truenas_talos_containers : name => [
      {
        apiVersion = "v1alpha1"
        kind       = "EtcFileConfig"
        name       = trimprefix(local.talos_tailscale_serve_config_path, "/etc/")
        mode       = parseint("600", 8)
        contents   = local.tailscale_cluster_serve_configs[container.cluster]
      },
      {
        apiVersion = "v1alpha1"
        kind       = "ContainerConfig"
        name       = "tailscale"
        image      = local.versions.images.tailscale
        environment = [
          for key, value in local.talos_container_tailscale_environment[name] : "${key}=${value}"
        ]
        dependsOn = {
          networks = ["addresses", "etcfiles"]
          paths    = ["/dev/net/tun", local.talos_tailscale_serve_config_path, local.talos_container_tailscale_state_directory]
        }
        mounts = [
          {
            hostPath = {
              source      = "/dev/net/tun"
              destination = "/dev/net/tun"
            }
          },
          {
            hostPath = {
              source      = dirname(local.talos_tailscale_serve_config_path)
              destination = dirname(local.talos_tailscale_serve_config_path)
              options     = ["ro"]
            }
          },
          {
            hostPath = {
              source      = local.talos_container_tailscale_state_directory
              destination = local.talos_container_tailscale_state_directory
            }
          },
        ]
        network = { mode = "host" }
        security = {
          profile = "privileged"
          capabilities = {
            add  = ["NET_ADMIN", "NET_RAW"]
            drop = ["ALL"]
          }
        }
      },
    ]
  }

  talos_container_tailscale_environment = {
    for name, container in local.truenas_talos_containers : name => {
      TS_AUTH_ONCE              = "true"
      TS_AUTHKEY                = data.terraform_remote_state.cloud.outputs.tailscale_node_auth_keys[name]
      TS_DEBUG_OMIT_LOCAL_ADDRS = "true"
      TS_DEBUG_PRETENDPOINT     = "${container.address}:${local.talos_tailscale_port}"
      TS_HOSTNAME               = container.device_name
      TS_SERVE_CONFIG           = local.talos_tailscale_serve_config_path
      TS_STATE_DIR              = local.talos_container_tailscale_state_directory
      TS_TAILSCALED_EXTRA_ARGS  = "--port=${local.talos_tailscale_port}"
      TS_USERSPACE              = "false"
    }
  }

  # Setting evictionHard replaces every default signal, so all of them are listed.
  talos_kubelet_eviction_hard = {
    "imagefs.available"  = "10%"
    "imagefs.inodesFree" = "5%"
    "memory.available"   = "100Mi"
    "nodefs.available"   = "10%"
    "nodefs.inodesFree"  = "5%"
  }

  talos_machine_bootstrap_nodes = {
    for name, node in local.talos_nodes : name => node
    if node.machine_type == "controlplane" && try(node.bootstrap, false)
  }

  talos_machine_configuration_documents = {
    for name, node in local.talos_nodes_installed : name => concat([
      {
        apiVersion = "v1alpha1"
        kind       = "KubeletConfig"
        config     = { evictionHard = local.talos_kubelet_eviction_hard }
      },
      {
        apiVersion = "v1alpha1"
        kind       = "ResolverConfig"
        hostDNS = {
          enabled              = true
          forwardKubeDNSToHost = true
          resolveMemberNames   = true
        }
      },
      ], length(node.sysctls) > 0 ? [{
        apiVersion = "v1alpha1"
        kind       = "SysctlConfig"
        params     = node.sysctls
        }] : [], length(node.time_servers) > 0 ? [{
        apiVersion = "v1alpha1"
        kind       = "TimeSyncConfig"
        ntp        = { servers = node.time_servers }
      }] : [], local.talos_machine_configuration_documents_common[name], [
      {
        apiVersion = "v1alpha1"
        kind       = "ExtensionServiceConfig"
        name       = "tailscale"
        environment = compact([
          "TS_AUTHKEY=${data.terraform_remote_state.cloud.outputs.tailscale_node_auth_keys[name]}",
          # Keep Cilium's address out of the advertised endpoints: the firewall rule below is
          # stateful, so two nodes probing each other at once still open a path through the tunnel.
          "TS_DEBUG_OMIT_LOCAL_ADDRS=true",
          # The router does not hairpin to the NATed endpoint and saturn's container has no IPv6, so
          # same-site peers need the LAN addresses advertised explicitly or they relay through DERP.
          length(local.talos_node_tailscale_endpoints[name]) > 0 ? "TS_DEBUG_PRETENDPOINT=${join(",", local.talos_node_tailscale_endpoints[name])}" : null,
          "TS_HOSTNAME=${local.machine_tailscale_names[name]}",
          "TS_EXTRA_ARGS=--accept-routes=true --advertise-exit-node --reset",
          "TS_SERVE_CONFIG=${local.talos_tailscale_serve_config_path}",
          "TS_TAILSCALED_EXTRA_ARGS=--port=${local.talos_tailscale_port}",
        ])
        configFiles = [{
          content   = name == local.clusters[node.cluster].public_node ? local.tailscale_external_ingress_configs[node.cluster] : local.tailscale_cluster_serve_configs[node.cluster]
          mountPath = local.talos_tailscale_serve_config_path
        }]
      },
      local.talos_user_volume_local_path,
      ], node.install_disk_selector != null ? [{
        apiVersion = "v1alpha1"
        kind       = "UnattendedInstallConfig"
        installer = {
          image = can(local.talos_node_images[name]) ? data.talos_image_factory_urls.node[name].urls.installer : data.talos_image_factory_urls.cluster[node.cluster].urls.installer
        }
        provisioning = {
          diskSelector = {
            match = node.install_disk_selector
          }
        }
      }] : [], [
      # Declaring a link disables implicit DHCP, so configure the active port too.
      for interface in try(local.machines[name].interfaces, []) : merge(
        {
          apiVersion = "v1alpha1"
          kind       = try(interface.disabled, false) ? "LinkConfig" : "DHCPv4Config"
          name       = interface.name
        },
        try(interface.disabled, false) ? { up = false } : {},
      )
      if node.configuration_delivery == "direct"
    ], node.configuration)
  }

  talos_machine_configuration_documents_common = {
    for name, node in local.talos_nodes : name => concat([
      {
        apiVersion = "v1alpha1"
        kind       = "KubeFlannelCNIConfig"
        "$patch"   = "delete"
      },
      {
        apiVersion     = "v1alpha1"
        kind           = "KubeNetworkConfig"
        podSubnets     = [local.clusters[node.cluster].pod_subnet]
        serviceSubnets = [local.clusters[node.cluster].service_subnet]
      },
      {
        apiVersion = "v1alpha1"
        kind       = "KubeNodeConfig"
        labels = merge(
          { "node.${local.domains.services}/network" = name == local.clusters[node.cluster].public_node ? "external" : "internal" },
          node.configuration_delivery == "container" ? { "node.${local.domains.services}/container" = "true" } : {},
          node.dedicated != null ? { "node.${local.domains.services}/dedicated" = node.dedicated } : {},
        )
        nodeIP = {
          validSubnets = [try("${node.tailscale_address}/32", local.tailscale_ipv4_cidr)]
        }
        taints = node.dedicated != null ? { "node.${local.domains.services}/dedicated" = "${node.dedicated}:NoSchedule" } : { "$patch" = "delete" }
      },
      # A peer that reaches Tailscale at a Cilium address routes it through Cilium's
      # tunnel, which runs over Tailscale. The nodes omit those addresses from their
      # endpoints; refusing Tailscale's port from the pod subnet is the second layer.
      {
        apiVersion = "v1alpha1"
        kind       = "NetworkRuleConfig"
        name       = "tailscale"
        portSelector = {
          ports    = [local.talos_tailscale_port]
          protocol = "udp"
        }
        ingress = [
          { subnet = "0.0.0.0/0", except = local.clusters[node.cluster].pod_subnet },
          { subnet = "::/0" },
        ]
      },
      # Cilium writes pod identities into the packet mark, and identities with
      # id % 256 == 8 set Tailscale's bypass mark (0x80000/0xff0000). Its rules
      # from 5210 then send that pod's VXLAN to peer nodes out the LAN instead
      # of tailscale0. Look up Tailscale's table for tailnet addresses first.
      {
        apiVersion = "v1alpha1"
        kind       = "RoutingRuleConfig"
        name       = "5200"
        dst        = local.tailscale_ipv4_cidr
        table      = "52"
      },
      {
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        auto       = "off"
        hostname   = name
      },
      ],
      # Map both DNS families to the IPv4 gateway so AAAA cannot fall back to the public issuer.
      [for prefix in ["", "::ffff:"] : {
        apiVersion = "v1alpha1"
        kind       = "StaticHostConfig"
        name       = "${prefix}${local.clusters[node.cluster].tailscale_ingress_target}"
        hostnames  = [trimprefix(local.access.oidc_issuer_url, "https://")]
      }],
      [for document in [
        local.talos_cluster_authentication_configuration,
        # Collect pods left Failed by graceful node shutdowns instead of waiting for 12,500.
        {
          apiVersion = "v1alpha1"
          kind       = "KubeControllerManagerConfig"
          extraArgs  = { "terminated-pod-gc-threshold" = "20" }
        },
        {
          apiVersion = "v1alpha1"
          kind       = "KubeProxyConfig"
          enabled    = false
        },
      ] : document if node.machine_type == "controlplane"],
    )
  }

  talos_node_images = {
    for name, node in local.talos_nodes_installed : name => node
    if can(node.image)
  }

  talos_node_tailscale_endpoints = {
    for name, node in local.talos_nodes_installed : name => [
      for interface in try(local.machines[name].interfaces, []) : "${interface.address}:${local.talos_tailscale_port}"
      if can(interface.address)
    ]
  }

  talos_nodes_installed = {
    for name, node in local.talos_nodes : name => node
    if node.configuration_delivery != "container"
  }

  talos_tailscale_port = 41641

  talos_tailscale_serve_config_path = "/etc/tailscale/serve.json"

  talos_user_volume_local_path = {
    apiVersion = "v1alpha1"
    kind       = "UserVolumeConfig"
    name       = "local-path-provisioner"
    volumeType = "directory"
  }

  truenas_talos_container_kubelet_configurations = {
    for name, container in local.truenas_talos_containers : name => {
      machine = {
        kubelet = {
          image = "ghcr.io/siderolabs/kubelet:${local.clusters[container.cluster].kubernetes_version}"
          extraMounts = [
            {
              destination = local.talos_dataset_root
              options     = ["rbind", "rslave", "rw"]
              source      = local.talos_dataset_root
              type        = "bind"
            },
          ]
          extraConfig = {
            # Unused images age out; the dataset is shared, so its usage never triggers GC.
            imageGCHighThresholdPercent = 100
            imageGCLowThresholdPercent  = 98
            imageMaximumGCAge           = "168h"

            # A larger node filesystem reserve takes too much of the shared model disk.
            evictionHard = merge(local.talos_kubelet_eviction_hard, { "nodefs.available" = "1%" })

            kubeReserved = {
              memory = "1Gi"
            }
            systemReserved = {
              memory = "${floor(local.machines[name].memory_bytes / 1024) - container.memory_gib * 1024 * 1024}Ki"
            }
          }
        }
      }
    }
  }
}

resource "talos_cluster_kubeconfig" "cluster" {
  for_each = local.clusters

  client_configuration = talos_machine_secrets.cluster[each.key].client_configuration
  endpoint             = local.talos_cluster_api_addresses[each.key]
  node                 = local.talos_cluster_api_addresses[each.key]

  timeouts = {
    create = "10m"
    update = "10m"
  }

  depends_on = [talos_machine_bootstrap.control_plane]
}

resource "talos_image_factory_schematic" "cluster" {
  for_each = local.clusters

  schematic = yamlencode({
    customization = {
      systemExtensions = {
        officialExtensions = each.value.image.extensions
      }
    }
  })
}

resource "talos_image_factory_schematic" "node" {
  for_each = local.talos_node_images

  schematic = yamlencode({
    customization = merge(
      {
        systemExtensions = {
          officialExtensions = each.value.image.extensions
        }
      },
      length(try(each.value.image.extra_kernel_args, [])) > 0 ? {
        extraKernelArgs = each.value.image.extra_kernel_args
      } : {},
    )
  })
}

resource "talos_machine_bootstrap" "control_plane" {
  for_each = local.talos_machine_bootstrap_nodes

  client_configuration_wo = talos_machine_secrets.cluster[each.value.cluster].client_configuration
  endpoint                = each.value.address
  node                    = each.value.address

  timeouts = {
    create = "10m"
  }

  lifecycle {
    precondition {
      condition     = try(each.value.configuration_delivery == "container" ? talos_machine_configuration_apply.container[each.key].id : talos_machine_configuration_apply.node[each.key].id, "") != ""
      error_message = "Deliver this node's Talos configuration before bootstrapping it."
    }
  }
}

resource "talos_machine_configuration_apply" "container" {
  for_each = local.truenas_talos_containers

  apply_mode                     = "no_reboot"
  client_configuration_wo        = talos_machine_secrets.cluster[each.value.cluster].client_configuration
  endpoint                       = each.value.address
  machine_configuration_input_wo = data.talos_machine_configuration.container[each.key].machine_configuration
  node                           = each.value.address

  on_destroy = {
    graceful = false
    reboot   = false
    reset    = false
  }

  lifecycle {
    precondition {
      condition     = can(data.terraform_remote_state.lan.outputs.talos_container_apps[each.key])
      error_message = "Apply the lan stack to create this node's TrueNAS container before configuring it."
    }

    precondition {
      condition     = onepassword_item.talos_recovery[each.value.cluster].uuid != ""
      error_message = "Store this cluster's Talos recovery material before applying container configuration."
    }
  }
}

resource "talos_machine_configuration_apply" "node" {
  for_each = local.talos_nodes_installed

  # Direct installs start on the LAN before their new Tailscale identity exists.
  apply_mode                     = "no_reboot"
  client_configuration_wo        = talos_machine_secrets.cluster[each.value.cluster].client_configuration
  endpoint                       = each.value.configuration_delivery == "direct" ? each.value.address : local.talos_client_endpoints[each.key][0]
  machine_configuration_input_wo = data.talos_machine_configuration.node[each.key].machine_configuration
  node                           = each.value.configuration_delivery == "direct" ? each.value.address : local.talos_client_endpoints[each.key][0]

  on_destroy = {
    graceful = false
    reboot   = false
    reset    = false
  }

  timeouts = {
    create = "10m"
    update = "10m"
  }

  depends_on = [oci_core_instance.node]

  lifecycle {
    precondition {
      condition     = onepassword_item.talos_recovery[each.value.cluster].uuid != ""
      error_message = "Store this cluster's Talos recovery material before applying node configuration."
    }
  }
}

resource "talos_machine_secrets" "cluster" {
  for_each = local.clusters

  talos_version = each.value.talos_version

  lifecycle {
    # The provider regenerates every cluster secret when this changes; it only
    # sets generation defaults, so upgrades must leave the secrets alone.
    ignore_changes  = [talos_version]
    prevent_destroy = true
  }
}
