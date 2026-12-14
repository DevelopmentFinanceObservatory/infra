resource "google_storage_bucket" "dc_artifacts" {
  count                    = var.application_stores_only ? 0 : 1
  public_access_prevention = "enforced"
}
