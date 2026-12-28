locals {
  b2_cluster_buckets = merge([
    for cluster_name, cluster in local.clusters : {
      for bucket_name, bucket in try(cluster.backblaze, {}) : "${cluster_name}/${bucket_name}" => {
        bucket         = bucket.bucket
        cluster        = cluster_name
        key_name       = "cluster-${cluster_name}-${bucket_name}"
        retention_days = try(bucket.retention_days, null)
        title          = "Backblaze B2: ${bucket.name}"
      }
    }
  ]...)

  b2_clusters = toset([for name, cluster in local.clusters : name if can(cluster.backblaze)])
  b2_endpoint = local.provider_settings.providers.backblaze.endpoint
  b2_hosts    = toset([for name, machine in local.machines : name if try(machine.backblaze, false)])
}

resource "b2_application_key" "cluster" {
  for_each = local.b2_clusters

  key_name = "cluster-${each.key}"

  capabilities = [
    "listBuckets",
    "listKeys",
    "readBucketEncryption",
    "writeBucketEncryption",
    "writeBuckets",
    "writeKeys",
  ]
}

resource "b2_application_key" "cluster_bucket" {
  for_each = local.b2_cluster_buckets

  bucket_ids = [b2_bucket.cluster[each.key].id]
  key_name   = each.value.key_name

  capabilities = [
    "deleteFiles",
    "listBuckets",
    "listFiles",
    "readBuckets",
    "readFiles",
    "shareFiles",
    "writeFiles",
  ]
}

resource "b2_application_key" "host" {
  for_each = local.b2_hosts

  # HAOS and TrueNAS require the legacy single-bucket application key format.
  bucket_id = b2_bucket.host[each.key].id
  key_name  = "host-${each.key}"

  capabilities = [
    "deleteFiles",
    "listBuckets",
    "listFiles",
    "readBuckets",
    "readFiles",
    "shareFiles",
    "writeFiles",
  ]
}

resource "b2_bucket" "cluster" {
  for_each = local.b2_cluster_buckets

  bucket_name = each.value.bucket
  bucket_type = "allPrivate"

  default_server_side_encryption {
    algorithm = "AES256"
    mode      = "SSE-B2"
  }

  # Uploads hide a day before the retention ends, then delete a day later.
  lifecycle_rules {
    days_from_hiding_to_deleting  = 1
    days_from_uploading_to_hiding = try(each.value.retention_days - 1, null)
    file_name_prefix              = ""
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "b2_bucket" "host" {
  for_each = local.b2_hosts

  bucket_name = "excloo-${each.key}"
  bucket_type = "allPrivate"

  default_server_side_encryption {
    algorithm = "AES256"
    mode      = "SSE-B2"
  }

  lifecycle_rules {
    days_from_hiding_to_deleting = 1
    file_name_prefix             = ""
  }

  lifecycle {
    prevent_destroy = true
  }
}
