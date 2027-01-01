# Declared here for its lifecycle rules. The upstream storage module takes none,
# and its next apply would strip rules added to its bucket by other means. The
# moved block below moves the module's bucket to this resource in place.
resource "google_storage_bucket" "dc_artifacts" {
  name                        = var.storage_artifacts_bucket_name
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true
  force_destroy               = !var.stateful_deletion_protection

  # The upstream module reads the same variable, so the two names cannot differ.
  # Its default is empty.
  lifecycle {
    precondition {
      condition     = var.storage_artifacts_bucket_name != ""
      error_message = "storage_artifacts_bucket_name is empty. Set it in this environment's dfo.auto.tfvars."
    }
  }

  # Dataflow's temp and staging files, read only within the run that wrote them.
  lifecycle_rule {
    condition {
      age            = 7
      matches_prefix = ["ingestion/internal/temp/"]
    }
    action {
      type = "Delete"
    }
  }

  # Outputs that the run itself loads into Spanner. A month covers debugging
  # afterwards.
  lifecycle_rule {
    condition {
      age            = 30
      matches_prefix = ["ingestion/internal/datacommons/"]
    }
    action {
      type = "Delete"
    }
  }

  # A Dataflow worker that dies in an upload leaves an incomplete one behind. A
  # week is longer than any run.
  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "AbortIncompleteMultipartUpload"
    }
  }
}

moved {
  from = module.stack.module.storage.google_storage_bucket.artifacts_bucket[0]
  to   = google_storage_bucket.dc_artifacts
}
