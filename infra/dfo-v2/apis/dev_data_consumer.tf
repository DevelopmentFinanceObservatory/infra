# A Spanner read bills the caller's project, so the builders' reads of dev's
# database need the Spanner API enabled here. No Spanner instance lives in v2.
resource "google_project_service" "spanner_consumer" {
  count              = var.use_dev_mixer ? 1 : 0
  project            = var.project_id
  service            = "spanner.googleapis.com"
  disable_on_destroy = false
}
