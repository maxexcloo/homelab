data "onepassword_vault" "configured" {
  for_each = local.onepassword_vaults

  name = each.value
}

locals {
  onepassword_kubeconfig_documents = {
    for name, configuration in talos_cluster_kubeconfig.cluster :
    name => yamldecode(configuration.kubeconfig_raw)
  }

  onepassword_kubeconfig_note_values = {
    for name, document in local.onepassword_kubeconfig_documents : name => yamlencode(merge(document, {
      clusters = [
        for kubeconfig_cluster in document.clusters : merge(kubeconfig_cluster, {
          cluster = merge(kubeconfig_cluster.cluster, {
            server = local.talos_cluster_endpoints[name]
          })
        })
      ]
    }))
  }
}

resource "onepassword_item" "kubeconfig" {
  for_each = local.clusters

  category   = "secure_note"
  note_value = local.onepassword_kubeconfig_note_values[each.key]
  tags       = [local.access.onepassword.ownership_tag]
  title      = "Platform: Kubernetes Client Configuration"
  vault      = data.onepassword_vault.configured["cluster/${each.key}"].uuid
}

resource "onepassword_item" "talos_recovery" {
  for_each = local.clusters

  category = "secure_note"
  title    = "Talos Recovery: ${each.key}"
  vault    = data.onepassword_vault.configured["homelab"].uuid

  note_value = jsonencode({
    client_configuration = talos_machine_secrets.cluster[each.key].client_configuration
    cluster_name         = each.key
    machine_secrets      = talos_machine_secrets.cluster[each.key].machine_secrets
    talos_version        = each.value.talos_version
  })

  lifecycle {
    prevent_destroy = true
  }
}

resource "onepassword_item" "talosconfig" {
  for_each = local.clusters

  category   = "secure_note"
  note_value = data.talos_client_configuration.cluster[each.key].talos_config
  tags       = [local.access.onepassword.ownership_tag]
  title      = "Platform: Talos Client Configuration"
  vault      = data.onepassword_vault.configured["cluster/${each.key}"].uuid
}
