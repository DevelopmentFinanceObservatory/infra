# An immutable cache of spec definitions that data-mcp writes on `search` and
# reads back on `get_data`, keyed by a hash of their contents.

# Bucket names are unique across all of GCP, hence the project id prefix.
resource "google_storage_bucket" "definition_store" {
  name     = "${var.project_id}-ai-definition-store"
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  versioning {
    enabled = false
  }
  force_destroy = false

  lifecycle_rule {
    condition {
      age = 30
    }
    action {
      type = "Delete"
    }
  }

  # Soft delete keeps a deleted object for 7 days by default, which would bill a
  # second copy of every expired cache entry for a week.
  soft_delete_policy {
    retention_duration_seconds = 0
  }

  # No CORS block: data-mcp reads definitions server-side, and no browser
  # fetches them.

  lifecycle {
    prevent_destroy = true
  }
}

# The runtime never deletes, since the lifecycle rule expires objects, so it
# gets objectCreator and objectViewer only.
resource "google_storage_bucket_iam_member" "definition_store_creator" {
  bucket = google_storage_bucket.definition_store.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${module.ai_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "definition_store_viewer" {
  bucket = google_storage_bucket.definition_store.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.ai_service.runtime_service_account_email}"
}
