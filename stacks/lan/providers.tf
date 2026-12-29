# Reads OP_CONNECT_HOST and OP_CONNECT_TOKEN for the machine's own Connect server.
provider "onepassword" {}

# OpenTofu expands provider instances before evaluating modules, so this can't use module.inventory.
locals {
  truenas_provider_hosts = toset([
    for name, machine in jsondecode(file("${path.module}/../../inventory.json")).machines : name
    if machine.platform == "truenas"
  ])
}

provider "truenas" {
  for_each = local.truenas_provider_hosts

  alias    = "hosts"
  api_key  = var.truenas_connections[each.key].api_key
  endpoint = "${replace(trimsuffix(var.truenas_connections[each.key].url, "/"), "https://", "wss://")}/api/current"
}
