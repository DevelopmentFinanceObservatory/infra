# These count changes stay in v2 so that dev and prod addresses do not change.
# The builders read dev's Spanner, BigQuery connection and mixer, read-only,
# until the drain removes every dev grant.
resource "google_spanner_database_iam_member" "graph_release_job_spanner_reader" {
  count = var.replay_drained ? 0 : 1
}

resource "google_project_iam_member" "origin_catalogue_job_bigquery_job_user" {
  count = var.replay_drained ? 0 : 1
}

resource "google_bigquery_connection_iam_member" "origin_catalogue_job_connection_user" {
  count = var.replay_drained ? 0 : 1
}

resource "google_spanner_database_iam_member" "origin_catalogue_job_spanner_reader" {
  count = var.replay_drained ? 0 : 1
}

resource "google_spanner_instance_iam_member" "origin_catalogue_job_spanner_instance_viewer" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_origin_catalogue_job" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_graph_release_job" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "graph_release_job_dc_viewer" {
  count = var.replay_drained ? 0 : 1
}

# Keep the replay configuration at shutdown without retaining service access.
module "apis_service" {
  min_instances = var.replay_drained ? 0 : var.apis_min_instances
}

resource "google_cloud_run_v2_service_iam_member" "graph_generation_dc_viewer" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "graph_generation_dc_viewer_worker" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_apis" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_datasets_worker" {
  count = var.replay_drained ? 0 : 1
}

resource "google_cloud_run_v2_service_iam_member" "dc_invoker_search_catalogue_job" {
  count = var.replay_drained ? 0 : 1
}
