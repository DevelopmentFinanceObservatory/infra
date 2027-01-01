# dfo-apis keys its graph-derived caches on the DC service's serving revision,
# which changes after each ingestion. Reading it through the Cloud Run Admin API
# needs `roles/run.viewer` on that service.
resource "google_cloud_run_v2_service_iam_member" "graph_generation_dc_viewer" {
  project  = local.datacommons_project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.viewer"
  member   = "serviceAccount:${module.apis_service.runtime_service_account_email}"
}

resource "google_cloud_run_v2_service_iam_member" "graph_generation_dc_viewer_worker" {
  project  = local.datacommons_project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.viewer"
  member   = google_service_account.datasets_worker.member
}
