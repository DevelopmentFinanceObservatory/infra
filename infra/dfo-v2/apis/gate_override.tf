# Keep cleanup independent of publication and speculative rendering.
module "psc_network" {
  subnet_cidr = "10.101.3.0/24"
}

resource "google_cloud_scheduler_job" "datasets_maintenance" {
  paused = each.key == "render-ahead" && !var.graph_release_enabled
}

resource "google_cloud_scheduler_job" "origin_catalogue" {
  paused = !var.graph_release_enabled
}

resource "google_cloud_scheduler_job" "search_catalogue" {
  paused = !var.graph_release_enabled
}
