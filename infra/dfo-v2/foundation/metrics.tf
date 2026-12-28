# The gate reads only these structured API events. Keep other request logs,
# worker activity and the fixture job outside this linked dataset.
resource "google_logging_project_bucket_config" "memo" {
  project          = local.project
  location         = local.region
  bucket_id        = "dfo-v2-memo"
  retention_days   = 14
  enable_analytics = true
}

resource "google_logging_project_sink" "memo" {
  project                = local.project
  name                   = "dfo-v2-memo"
  destination            = "logging.googleapis.com/${google_logging_project_bucket_config.memo.id}"
  unique_writer_identity = true
  filter                 = <<-EOT
    resource.type="cloud_run_revision"
    AND resource.labels.service_name="dfo-v2-apis"
    AND resource.labels.location="northamerica-northeast1"
    AND (jsonPayload.event="graph_release_swapped" OR
      (jsonPayload.event="request_metrics" AND jsonPayload.route="/api/search/resolve") OR
      (jsonPayload.event="v2_request" AND jsonPayload.route="/v2/search/resolve"))
  EOT
}

resource "google_logging_linked_dataset" "memo" {
  link_id = "dfo_logs"
  bucket  = google_logging_project_bucket_config.memo.id
}
