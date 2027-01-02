# Keep cleanup independent of publication and speculative rendering.
module "psc_network" {
  subnet_cidr = "10.101.3.0/24"
}

resource "google_cloud_scheduler_job" "datasets_maintenance" {
  # A fresh stack has no maintenance executable. Refresh the job after the
  # first deploy so cleanup starts independently of the measurement window.
  paused = (
    var.replay_drained ||
    startswith(google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].image, "gcr.io/cloudrun/hello") ||
    (each.key == "render-ahead" && !var.graph_release_enabled)
  )
}

resource "google_cloud_scheduler_job" "origin_catalogue" {
  paused = var.replay_drained || !(var.graph_release_enabled || var.origin_catalogue_schedule_enabled)
}

resource "google_cloud_scheduler_job" "search_catalogue" {
  paused = !var.graph_release_enabled
}
