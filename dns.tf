locals {
  dns_machine_services = merge([
    for service_key, service in local.machine_services : {
      for hostname in service.hostnames : "${service_key}${hostname == service.hostname ? "" : "/${hostname}"}" => {
        content  = try(service.dns_lan, false) ? local.machine_private_ipv4_addresses[service.machine] : local.machine_fqdns[service.machine]
        hostname = hostname
        machine  = service.machine
        type     = try(service.dns_lan, false) ? "A" : "CNAME"
        zone     = one([for zone in local.cloudflare_zones : zone if endswith(".${hostname}", ".${zone}")])
      }
    }
    if try(service.dns_record, false)
  ]...)

  dns_records = {
    for record_key, record in merge(local.dns_records_derived_specs, local.dns_records_manual) : record_key => merge(
      {
        comment  = local.managed_comment
        priority = null
        proxied  = false
        ttl      = 1
      },
      record,
    )
  }

  dns_records_derived_specs = merge(
    {
      for record_key, entry in local.dns_records_resend : "resend/${record_key}" => {
        content  = entry.record.value
        name     = "${entry.record.name}.${entry.zone}"
        priority = try(tonumber(entry.record.priority), null)
        type     = entry.record.type
        zone     = entry.zone
      }
    },
    {
      for zone in local.cloudflare_zones : "acme-delegation/${zone}" => {
        content = "_acme-challenge.${zone}.${local.domains.acme}"
        name    = "_acme-challenge.${zone}"
        type    = "CNAME"
        zone    = zone
      }
      if zone != local.domains.acme
    },
    {
      for name, consumer in local.cloudflare_consumers_acme : "acme/${name}" => {
        content = consumer.target_hostname
        name    = "_acme-challenge.${consumer.challenge_hostname}"
        type    = "CNAME"
        zone    = consumer.challenge_zone
      }
      if consumer.challenge_mode == "delegated"
    },
    {
      for cluster_name in keys(local.clusters) : "cluster/${cluster_name}/api" => {
        content = local.talos_cluster_api_addresses[cluster_name]
        name    = "api.${cluster_name}.${local.domains.services}"
        type    = "A"
        zone    = local.domains.services
      }
    },
    {
      for cluster_name, cluster in local.clusters : "cluster/${cluster_name}/public" => {
        content = oci_core_instance.node[cluster.public_node].public_ip
        name    = "public.${cluster_name}.${local.domains.services}"
        type    = "A"
        zone    = local.domains.services
      }
      if try(local.machines[cluster.public_node].oci.assign_public_ip, false)
    },
    {
      for cluster_name in keys(local.clusters) : "cluster/${cluster_name}/tailscale" => {
        content = local.tailscale_service_addresses[tailscale_service.cluster_ingress[cluster_name].name].ipv4
        name    = "*.${cluster_name}.${local.domains.services}"
        type    = "A"
        zone    = local.domains.services
      }
    },
    {
      for cluster_name in keys(local.clusters) : "cluster/${cluster_name}/tailscale-aaaa" => {
        content = local.tailscale_service_addresses[tailscale_service.cluster_ingress[cluster_name].name].ipv6
        name    = "*.${cluster_name}.${local.domains.services}"
        type    = "AAAA"
        zone    = local.domains.services
      }
    },
    {
      for cluster_name in keys(local.clusters) : "cluster/${cluster_name}/tailscale-external" => {
        content = local.tailscale_service_addresses[tailscale_service.external_ingress[cluster_name].name].ipv4
        name    = "private-external.${cluster_name}.${local.domains.services}"
        type    = "A"
        zone    = local.domains.services
      }
    },
    {
      for cluster_name in keys(local.clusters) : "cluster/${cluster_name}/tailscale-external-aaaa" => {
        content = local.tailscale_service_addresses[tailscale_service.external_ingress[cluster_name].name].ipv6
        name    = "private-external.${cluster_name}.${local.domains.services}"
        type    = "AAAA"
        zone    = local.domains.services
      }
    },
    {
      for cluster_name in keys(local.cloudflare_consumers_tunnel) : "cluster/${cluster_name}/tunnel" => {
        content = "${cloudflare_zero_trust_tunnel_cloudflared.cluster[cluster_name].id}.cfargotunnel.com"
        name    = "tunnel.${cluster_name}.${local.domains.services}"
        type    = "CNAME"
        zone    = local.domains.services
      }
      if can(local.clusters[cluster_name])
    },
    {
      for route_key, route in local.cloudflare_tunnel_routes : "tunnel/${route_key}" => {
        content = "${cloudflare_zero_trust_tunnel_cloudflared.cluster[route.consumer].id}.cfargotunnel.com"
        name    = route.hostname
        proxied = true
        type    = "CNAME"
        zone    = route.zone
      }
    },
    {
      for service_key, service in local.dns_machine_services : "service/${service_key}" => {
        content = service.content
        name    = service.hostname
        type    = service.type
        zone    = service.zone
      }
    },
    {
      for service_key, service in local.dns_machine_services : "service-acme/${service_key}" => {
        content = local.cloudflare_consumers_acme[service.machine].target_hostname
        name    = "_acme-challenge.${service.hostname}"
        type    = "CNAME"
        zone    = service.zone
      }
      if try(local.cloudflare_consumers_acme[service.machine].challenge_mode, null) == "delegated"
    },
    {
      for name, tailscale_name in local.machine_tailscale_names : "machine/${name}/a" => {
        content = local.tailscale_device_addresses[tailscale_name].ipv4
        name    = local.machine_fqdns[name]
        type    = "A"
        zone    = local.domains.infrastructure
      }
      if try(local.tailscale_device_addresses[tailscale_name].ipv4, null) != null
    },
    {
      for name, tailscale_name in local.machine_tailscale_names : "machine/${name}/aaaa" => {
        content = local.tailscale_device_addresses[tailscale_name].ipv6
        name    = local.machine_fqdns[name]
        type    = "AAAA"
        zone    = local.domains.infrastructure
      }
      if try(local.tailscale_device_addresses[tailscale_name].ipv6, null) != null
    },
    {
      for name in keys(local.tailscale_machine_services) : "machine/${name}/a" => {
        content = local.tailscale_service_addresses[tailscale_service.machine[name].name].ipv4
        name    = local.machine_fqdns[name]
        type    = "A"
        zone    = local.domains.infrastructure
      }
    },
    {
      for name in keys(local.tailscale_machine_services) : "machine/${name}/aaaa" => {
        content = local.tailscale_service_addresses[tailscale_service.machine[name].name].ipv6
        name    = local.machine_fqdns[name]
        type    = "AAAA"
        zone    = local.domains.infrastructure
      }
    },
    {
      for name, machine in local.machines : "machine/${name}/public-a" => {
        content = try(machine.public_ipv4, oci_core_instance.node[name].public_ip)
        name    = local.machine_public_fqdns[name]
        type    = "A"
        zone    = local.domains.infrastructure
      }
      if try(machine.public_ipv4, null) != null || try(machine.oci.assign_public_ip, false)
    },
    {
      for name, machine in local.machines : "machine/${name}/public-aaaa" => {
        content = machine.public_ipv6
        name    = local.machine_public_fqdns[name]
        type    = "AAAA"
        zone    = local.domains.infrastructure
      }
      if try(machine.public_ipv6, null) != null
    },
  )

  dns_records_fastmail = {
    for dns_zone in local.dns_zones : dns_zone.name => [
      for record in local.provider_settings.dns.fastmail : merge(record, {
        content = replace(record.content, "{domain}", dns_zone.name)
      })
    ]
    if contains(try(dns_zone.providers, []), "fastmail")
  }

  dns_records_manual = {
    for entry in flatten([
      for dns_zone in local.dns_zones : [
        for record in concat(
          try(dns_zone.records, []),
          try(local.dns_records_fastmail[dns_zone.name], []),
          ) : {
          key = try(
            record.id,
            join("-", compact([
              record.type,
              replace(record.name, "@", "apex"),
              tostring(try(record.priority, null)),
            ])),
          )
          record = record
          zone   = dns_zone.name
        }
      ]
    ]) :
    "${entry.zone}-manual-${entry.key}" => merge(entry.record, {
      name = entry.record.name == "@" ? entry.zone : "${entry.record.name}.${entry.zone}"
      zone = entry.zone
    })
  }

  dns_records_resend = merge([
    for domain, settings in local.resend_domains : {
      for name, selector in {
        cname = "SPF/CNAME"
        dkim  = "DKIM/TXT"
        mx    = "SPF/MX"
        spf   = "SPF/TXT"
        } : "${domain}/${name}" => {
        zone = domain
        record = one([
          for record in resend_domain.configured[domain].records : record
          if "${record.record}/${record.type}" == selector
        ])
      }
      if name != "cname" || settings.cname
    }
  ]...)

  dns_zones = [
    for file_path in fileset(path.module, "data/dns/*.yaml") : yamldecode(file("${path.module}/${file_path}"))
  ]
}
