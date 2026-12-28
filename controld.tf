locals {
  control_d = local.provider_settings.providers.control_d

  control_d_filters = merge([
    for profile_name, profile in local.control_d.profiles : {
      for filter in try(profile.filters, []) : "${profile_name}/${filter}" => { filter = filter, profile = profile_name }
    }
  ]...)

  control_d_options = merge([
    for profile_name, profile in local.control_d.profiles : {
      for option in try(profile.options, []) : "${profile_name}/${option}" => { option = option, profile = profile_name }
    }
  ]...)

  control_d_rules = merge([
    for profile_name, profile in local.control_d.profiles : {
      for hostname, rule in try(profile.rules, {}) : "${profile_name}/${hostname}" => merge(rule, { hostname = hostname, profile = profile_name })
    }
  ]...)

  control_d_services = merge([
    for profile_name, profile in local.control_d.profiles : {
      for service, via in try(profile.services, {}) : "${profile_name}/${service}" => { profile = profile_name, service = service, via = via }
    }
  ]...)
}

resource "controld_custom_rule" "profile" {
  for_each = local.control_d_rules

  do         = each.value.do
  hostname   = each.value.hostname
  profile_id = controld_profile.default[each.value.profile].id
  status     = true
  via        = try(each.value.via, null)
}

# Answer AAAA with :: so Tailscale clients use the machine's Tailscale IPv4 address.
resource "controld_custom_rule" "service" {
  for_each = merge([
    for machine_name, machine in local.machines : {
      for service_name, service in machine.services : "${machine_name}/${service_name}" => {
        hostname = service.hostname
        via      = local.tailscale_device_addresses[local.machine_tailscale_names[machine_name]].ipv4
      }
      if try(service.dns_tailscale, false)
    }
  ]...)

  do         = 2
  hostname   = each.value.hostname
  profile_id = local.control_d.tailscale_profile
  status     = true
  via        = each.value.via
  via_v6     = "::"
}

resource "controld_default_rule" "default" {
  for_each = local.control_d.profiles

  do         = each.value.default_rule.do
  profile_id = controld_profile.default[each.key].id
  status     = true
  via        = try(each.value.default_rule.via, null)
}

resource "controld_device" "default" {
  for_each = local.control_d.devices

  icon       = each.value.icon
  learn_ip   = try(each.value.learn_ip, false)
  name       = each.key
  profile_id = controld_profile.default[each.value.profile].id
  stats      = 2

  # Replacing a device changes its resolver addresses. Its dynamic DNS name stays out of this public repository.
  lifecycle {
    ignore_changes  = [ddns_status, ddns_subdomain]
    prevent_destroy = true
  }
}

# The provider cannot read filter strictness: ads uses Balanced and malware also blocks malicious IPs.
resource "controld_filter" "default" {
  for_each = local.control_d_filters

  filter     = each.value.filter
  profile_id = controld_profile.default[each.value.profile].id
  status     = true
}

resource "controld_profile" "default" {
  for_each = local.control_d.profiles

  name = each.key

  lifecycle {
    prevent_destroy = true
  }
}

resource "controld_profile_option" "default" {
  for_each = local.control_d_options

  name       = each.value.option
  profile_id = controld_profile.default[each.value.profile].id
  status     = true
}

resource "controld_service" "default" {
  for_each = local.control_d_services

  do         = 3
  profile_id = controld_profile.default[each.value.profile].id
  service    = each.value.service
  status     = true
  via        = each.value.via
}
