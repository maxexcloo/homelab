data "unifi_firewall_zone" "configured" {
  for_each = local.provider_settings.providers.unifi.firewall_zones

  name = each.value
}

locals {
  unifi_clients = {
    for interface in local.machine_interface_assignments : interface.mac => {
      fixed_ip = interface.address != null ? interface.address : ""
      hostname = interface.primary && interface.local_dns ? local.machine_fqdns[interface.machine] : null
      mac      = interface.mac
      name     = local.machines[interface.machine].name
    }
    if local.machines[interface.machine].network == local.unifi_network
  }

  unifi_network = one([for machine in values(local.machines) : machine.network if machine.platform == "unifi"])
}

resource "unifi_client" "host" {
  for_each = local.unifi_clients

  allow_existing         = true
  fixed_ip               = each.value.fixed_ip
  local_dns_record       = each.value.hostname != null ? each.value.hostname : ""
  mac                    = each.value.mac
  name                   = each.value.name
  note                   = local.managed_comment
  skip_forget_on_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "unifi_client" "talos_container" {
  for_each = local.truenas_talos_containers

  allow_existing   = true
  fixed_ip         = each.value.address
  local_dns_record = "${each.value.name}-talos.${local.machines[each.key].network}.${local.domains.infrastructure}"
  mac              = each.value.mac
  name             = "${local.machines[each.key].name} (Talos)"
  note             = local.managed_comment
}

resource "unifi_firewall_policy" "configured" {
  for_each = local.provider_settings.providers.unifi.firewall_policies

  action               = each.value.action
  create_allow_respond = each.value.create_allow_respond
  enabled              = each.value.enabled
  ip_version           = each.value.ip_version
  name                 = each.value.name

  source = {
    matching_target = each.value.source.matching_target
    zone_id         = data.unifi_firewall_zone.configured[each.value.source.zone].id
  }

  destination = merge(
    {
      matching_target = each.value.destination.matching_target
      zone_id         = data.unifi_firewall_zone.configured[each.value.destination.zone].id
    },
    can(each.value.destination.machines) ? { ips = [for machine in each.value.destination.machines : local.machine_private_ipv4_addresses[machine]] } : {},
  )

  lifecycle {
    prevent_destroy = true
  }
}

resource "unifi_setting" "site" {
  site = "default"

  # IDS stays disabled and is managed in the UniFi UI. The provider's ips
  # block does not update the controller's threat-management settings.
  mgmt = {
    auto_upgrade = {
      enabled = true
      hour    = 3
    }

    # Leave SSH enabled and its keys unmanaged; the provider preserves omitted fields.
    ssh = {
      auth_password_enabled = false
    }
  }
}
