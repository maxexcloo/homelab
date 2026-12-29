# These records follow OCI's assigned addresses; the cloud stack owns every other record.
locals {
  dns_records = merge(
    {
      for cluster_name, cluster in local.clusters : "cluster/${cluster_name}/public" => {
        content = oci_core_instance.node[cluster.public_node].public_ip
        name    = "public.${cluster_name}.${local.domains.services}"
        zone    = local.domains.services
      }
      if try(local.machines[cluster.public_node].oci.assign_public_ip, false)
    },
    {
      for name, machine in local.machines : "machine/${name}/public-a" => {
        content = oci_core_instance.node[name].public_ip
        name    = local.machine_public_fqdns[name]
        zone    = local.domains.infrastructure
      }
      if try(machine.public_ipv4, null) == null && try(machine.oci.assign_public_ip, false)
    },
  )
}

resource "cloudflare_dns_record" "managed" {
  for_each = local.dns_records

  comment = local.managed_comment
  content = each.value.content
  name    = each.value.name
  proxied = false
  ttl     = 1
  type    = "A"
  zone_id = data.terraform_remote_state.cloud.outputs.cloudflare_zone_ids[each.value.zone]
}
