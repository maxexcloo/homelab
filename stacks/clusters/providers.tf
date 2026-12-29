provider "oci" {
  private_key                                      = base64decode(var.oci_private_key_base64)
  realm_specific_service_endpoint_template_enabled = true
  region                                           = one(local.oci_network_regions)
  tenancy_ocid                                     = var.oci_tenancy_ocid
}

# Reads OP_CONNECT_HOST and OP_CONNECT_TOKEN for the machine's own Connect server.
provider "onepassword" {}
