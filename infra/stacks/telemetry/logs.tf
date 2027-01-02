# The sink copies entries, so the _Default bucket keeps receiving them. Sinks
# route only entries written after they exist.
resource "google_logging_project_bucket_config" "telemetry" {
  project          = var.project_id
  location         = local.log_location
  bucket_id        = "${var.namespace}-telemetry"
  description      = "Cloud Run request logs and service and job stdout and stderr, for the analytics dbt build."
  retention_days   = var.log_retention_days
  enable_analytics = true

  depends_on = [google_project_service.apis]
}

# Matches by resource type, so a new or renamed service or job is routed with no
# change here. The website's usage-event lines stay out: they repeat the
# Postgres event table the website export copies, and their props have the first
# 500 characters of each search query. A sink to a bucket in its own project
# writes with no grant.
resource "google_logging_project_sink" "telemetry" {
  name        = "${var.namespace}-telemetry"
  description = "Routes Cloud Run request, stdout and stderr logs to the ${google_logging_project_bucket_config.telemetry.bucket_id} bucket."
  destination = "logging.googleapis.com/${google_logging_project_bucket_config.telemetry.id}"

  filter = <<-EOT
    (resource.type="cloud_run_revision" OR resource.type="cloud_run_job")
    AND (log_id("run.googleapis.com/requests") OR log_id("run.googleapis.com/stdout") OR log_id("run.googleapis.com/stderr"))
    AND NOT (resource.labels.service_name="${var.namespace}-website" AND jsonPayload.message="event")
  EOT

  unique_writer_identity = true
}

# Entries contain request IPs and user agents. Besides the analytics accounts
# and developers (analytics.tf), project-level BigQuery data roles reach them:
# the applier, dfo-prod-dc-ing-pst-sa and the project owners. If the linked
# dataset has BigQuery's default projectWriters and projectReaders entries, the
# project's editors (the default compute service account and the Google APIs
# service agent) and viewers (dfo-infra-planner) read it as well.
resource "google_logging_linked_dataset" "telemetry" {
  link_id     = "dfo_logs"
  bucket      = google_logging_project_bucket_config.telemetry.id
  description = "Log Analytics view of the ${google_logging_project_bucket_config.telemetry.bucket_id} bucket."
}

# The only record of the raw entries before the sink started on 2026-10-23.
# backfill_entries has caller IPs and user agents, so the access block is
# authoritative, unlike every other dataset in this stack: an apply removes any
# grant added outside it.
resource "google_bigquery_dataset" "logs_daily_archive" {
  dataset_id  = "logs_daily_archive"
  location    = local.bigquery_location
  description = "A copy of the logs_daily dataset, taken before its removal. backfill_entries holds raw Cloud Run log entries from before 23 Oct 2026, with caller IPs and user agents, so only project owners can read this dataset."

  labels = {
    purpose = "archive"
  }

  access {
    role          = "OWNER"
    special_group = "projectOwners"
  }

  lifecycle {
    prevent_destroy = true
  }
}
