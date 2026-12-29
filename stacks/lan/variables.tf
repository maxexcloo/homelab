variable "truenas_connections" {
  description = "TrueNAS API connections keyed by machine name, supplied by 1Password."
  sensitive   = true
  type = map(object({
    api_key = string
    url     = string
  }))
}
