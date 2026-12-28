# Adopts the zone ruleset and B2 buckets that Kubelab released.
data "b2_bucket" "migration" {
  for_each = local.b2_cluster_buckets

  bucket_name = each.value.bucket
}

data "cloudflare_rulesets" "migration" {
  for_each = local.cloudflare_tunnel_mtls_hostnames

  zone_id = data.cloudflare_zone.configured[each.key].zone_id
}

import {
  for_each = local.b2_cluster_buckets
  id       = data.b2_bucket.migration[each.key].bucket_id
  to       = b2_bucket.cluster[each.key]
}

import {
  for_each = local.cloudflare_tunnel_mtls_hostnames
  id = "zones/${data.cloudflare_zone.configured[each.key].zone_id}/${one([
    for ruleset in data.cloudflare_rulesets.migration[each.key].rulesets : ruleset.id
    if ruleset.kind == "zone" && ruleset.phase == "http_request_firewall_custom"
  ])}"
  to = cloudflare_ruleset.mtls[each.key]
}
