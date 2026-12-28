data "controld_devices" "import" {}

locals {
  control_d_import_profiles = {
    "Default"   = "569902sydbqvz"
    "Tailscale" = "653224sydwhf"
    "VPN - AU"  = "413561sydvpiv"
    "VPN - US"  = "787488sydnb3m"
  }
}

import {
  for_each = local.control_d_rules
  id       = "${local.control_d_import_profiles[each.value.profile]}/${each.value.hostname}"
  to       = controld_custom_rule.profile[each.key]
}

import {
  for_each = local.control_d_import_profiles
  id       = each.value
  to       = controld_default_rule.default[each.key]
}

import {
  for_each = local.control_d.devices
  id       = one([for device in data.controld_devices.import.devices : device.id if device.name == each.key])
  to       = controld_device.default[each.key]
}

import {
  for_each = local.control_d_filters
  id       = "${local.control_d_import_profiles[each.value.profile]}/${each.value.filter}"
  to       = controld_filter.default[each.key]
}

import {
  for_each = local.control_d_import_profiles
  id       = each.value
  to       = controld_profile.default[each.key]
}

import {
  for_each = local.control_d_options
  id       = "${local.control_d_import_profiles[each.value.profile]}/${each.value.option}"
  to       = controld_profile_option.default[each.key]
}

import {
  for_each = local.control_d_services
  id       = "${local.control_d_import_profiles[each.value.profile]}/${each.value.service}"
  to       = controld_service.default[each.key]
}

import {
  id = "dns_configuration"
  to = tailscale_dns_configuration.default
}

import {
  id = "tailnet_settings"
  to = tailscale_tailnet_settings.default
}
