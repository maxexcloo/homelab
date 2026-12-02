moved {
  from = cloudflare_dns_record.managed["service/mars/polaris"]
  to   = cloudflare_dns_record.managed["service/mars/punktfunk"]
}

moved {
  from = cloudflare_dns_record.managed["service-acme/mars/polaris"]
  to   = cloudflare_dns_record.managed["service-acme/mars/punktfunk"]
}
