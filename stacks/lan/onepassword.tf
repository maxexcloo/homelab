data "onepassword_vault" "configured" {
  for_each = local.onepassword_vaults

  name = each.value
}

locals {
  onepassword_truenas_smb_users = {
    for key, user in local.truenas_smb_users : key => user
    if try(user.generate_password, false)
  }
}

ephemeral "random_password" "truenas_smb" {
  for_each = local.onepassword_truenas_smb_users

  length  = local.onepassword_password_policy.length
  special = local.onepassword_password_policy.special
}

resource "onepassword_item" "s3_backup_access_key" {
  for_each = local.truenas_s3_backup_hosts

  category = "login"
  password = truenas_s3_access_key.backups[each.key].secret
  tags     = [local.access.onepassword.ownership_tag]
  title    = "Platform: S3 Backup Access Key"
  username = truenas_s3_access_key.backups[each.key].access_key
  vault    = data.onepassword_vault.configured["cluster/${each.key}"].uuid
}

resource "onepassword_item" "truenas_monitoring" {
  for_each = {
    for name in keys(local.clusters) : name => one(values(local.truenas_monitoring_hosts))
  }

  category = "login"
  password = truenas_api_key.monitoring[each.value.machine].key
  tags     = [local.access.onepassword.ownership_tag]
  title    = "Platform: TrueNAS Monitoring"
  url      = each.value.url
  username = truenas_user.monitoring[each.value.machine].username
  vault    = data.onepassword_vault.configured["cluster/${each.key}"].uuid
}

resource "onepassword_item" "truenas_smb" {
  for_each = local.onepassword_truenas_smb_users

  category            = "login"
  password_wo         = ephemeral.random_password.truenas_smb[each.key].result
  password_wo_version = 1
  title               = "SMB User: ${each.value.full_name} (${local.machine_fqdns[each.value.target]})"
  url                 = "smb://${local.machine_fqdns[each.value.target]}"
  username            = each.value.username
  vault               = data.onepassword_vault.configured["homelab"].uuid

  lifecycle {
    prevent_destroy = true
  }
}
