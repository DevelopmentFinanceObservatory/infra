# The lines contain raw client IPs, so the bucket keeps them for three days:
# long enough to find and repair a fault in the job that loads them into
# BigQuery.
#
# The delete rule matches the .log.gz suffix only, so Cloudflare's
# ownership-challenge-<random>.txt, which has no request data, stays for the
# edge-logs stack's plan to read.
resource "google_storage_bucket" "edge_logs" {
  name     = "${var.namespace}-edge-logs-${var.project_id}"
  project  = var.project_id
  location = local.bigquery_location

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = false
  }

  # GCS deletes an object some time after it reaches the age, usually within a
  # day, so a line lives three to four days
  # (https://cloud.google.com/storage/docs/lifecycle#behavior).
  lifecycle_rule {
    condition {
      age            = 3
      matches_suffix = [".log.gz"]
    }
    action {
      type = "Delete"
    }
  }

  # A soft-deleted object can be restored, raw IPs included.
  soft_delete_policy {
    retention_duration_seconds = 0
  }
}

# The role Cloudflare's GCS destination page asks for
# (https://developers.cloudflare.com/logs/logpush/logpush-job/enable-destinations/google-cloud-storage/).
resource "google_storage_bucket_iam_member" "edge_logs_cloudflare_logpush" {
  bucket = google_storage_bucket.edge_logs.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:logpush@cloudflare-data.iam.gserviceaccount.com"
}

output "edge_logs_bucket" {
  description = "Bucket Cloudflare Logpush writes the edge's dataset-read request lines to. Copy it into the edge-logs stack's edge_logpush_bucket."
  value       = google_storage_bucket.edge_logs.name
}
