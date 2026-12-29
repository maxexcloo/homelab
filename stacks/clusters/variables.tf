variable "oci_private_key_base64" {
  description = "OCI private key encoded as base64."
  sensitive   = true
  type        = string
}

variable "oci_talos_image_path" {
  default     = null
  description = "Absolute path to the prepared Talos Oracle image archive."
  type        = string
}

variable "oci_tenancy_ocid" {
  description = "OCI tenancy OCID."
  sensitive   = true
  type        = string
}
