data "unifi_firewall_zone" "configured" {
  for_each = local.provider_settings.providers.unifi.firewall_zones

  name = each.value
}

data "unifi_network" "configured" {
  for_each = toset(["Default", "IoT"])

  name = each.key
}

locals {
  unifi_clients = {
    for interface in local.machine_interface_assignments : interface.mac => {
      fixed_ip = interface.address != null ? interface.address : ""
      hostname = interface.primary && interface.local_dns ? local.machine_fqdns[interface.machine] : null
      mac      = interface.mac
      name     = local.machines[interface.machine].name
    }
    if !interface.disabled && local.machines[interface.machine].network == local.unifi_network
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

  lifecycle {
    prevent_destroy = true
  }
}

resource "unifi_firewall_policy" "configured" {
  for_each = local.provider_settings.providers.unifi.firewall_policies

  action                = each.value.action
  connection_state_type = try(each.value.connection_state_type, null)
  connection_states     = try(each.value.connection_states, null)
  create_allow_respond  = each.value.create_allow_respond
  enabled               = each.value.enabled
  ip_version            = each.value.ip_version
  name                  = each.value.name
  protocol              = try(each.value.protocol, null)

  source = {
    match_opposite_ports = try(each.value.source.match_opposite_ports, null)
    matching_target      = each.value.source.matching_target
    port                 = try(each.value.source.port, null)
    port_matching_type   = try(each.value.source.port_matching_type, null)
    zone_id              = data.unifi_firewall_zone.configured[each.value.source.zone].id
  }

  destination = merge(
    {
      match_opposite_ports = try(each.value.destination.match_opposite_ports, null)
      matching_target      = each.value.destination.matching_target
      port                 = try(each.value.destination.port, null)
      port_matching_type   = try(each.value.destination.port_matching_type, null)
      zone_id              = data.unifi_firewall_zone.configured[each.value.destination.zone].id
    },
    can(each.value.destination.machines) ? { ips = [for machine in each.value.destination.machines : local.machine_private_ipv4_addresses[machine]] } : {},
  )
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

# Luna is dual-homed, so Internal clients reaching IoT addresses must appear
# local to IoT for replies to return through the gateway.
resource "unifi_nat" "internal_iot" {
  description   = "Translate IoT to Internal"
  ip_version    = "IPV4"
  out_interface = data.unifi_network.configured["IoT"].id
  protocol      = "all"
  type          = "MASQUERADE"

  destination_filter = {
    filter_type     = "NETWORK_CONF"
    network_conf_id = data.unifi_network.configured["IoT"].id
  }

  source_filter = {
    filter_type     = "NETWORK_CONF"
    network_conf_id = data.unifi_network.configured["Default"].id
  }
}
