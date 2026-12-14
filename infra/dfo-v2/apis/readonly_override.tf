# A copied release needs no publisher access to Spanner or BigQuery.
# Keep these count changes local to v2 to preserve dev and prod addresses.
resource "google_spanner_database_iam_member" "graph_release_job_spanner_reader" {
  count = var.use_dev_mixer ? 0 : 1
}

resource "google_project_iam_member" "origin_catalogue_job_bigquery_job_user" {
  count = var.use_dev_mixer ? 0 : 1
}

resource "google_bigquery_connection_iam_member" "origin_catalogue_job_connection_user" {
  count = var.use_dev_mixer ? 0 : 1
}

resource "google_spanner_database_iam_member" "origin_catalogue_job_spanner_reader" {
  count = var.use_dev_mixer ? 0 : 1
}

resource "google_spanner_instance_iam_member" "origin_catalogue_job_spanner_instance_viewer" {
  count = var.use_dev_mixer ? 0 : 1
}

# Verifiers only read local publications. The builders have no dev access.
resource "google_cloud_run_v2_service_iam_member" "dc_invoker_origin_catalogue_job" {
  count = var.use_dev_mixer ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_graph_release_job" {
  count = var.use_dev_mixer ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "graph_release_job_dc_viewer" {
  count = var.use_dev_mixer ? 0 : 1
}
