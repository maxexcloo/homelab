# Kubelab adopts these; forget them without changing the live objects.
removed {
  from = cloudflare_zero_trust_access_application.app_launcher

  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_zero_trust_access_identity_provider.pocket_id

  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_zero_trust_access_policy.pocket_id

  lifecycle {
    destroy = false
  }
}

removed {
  from = onepassword_item.cloudflare_access

  lifecycle {
    destroy = false
  }
}
