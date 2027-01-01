# The dfo-docs repository publishes each corpus version under
# "versions/<version>/" and then overwrites "current.json", a pointer to the
# live version.
#
# The bucket is dedicated, because GCS has no prefix-scoped IAM. The default
# seven-day soft delete lets a pruning mistake be undone. It has no lifecycle
# rule: an age rule cannot tell the live version from an old one, and after a
# quiet quarter would delete it. The publish workflow prunes old versions
# itself.

# dfo-prod's publisher reads the staging bucket to promote a corpus version into
# production. Copied from the dfo-prod website stack's
# `docs_publisher_service_account` output, so this plan never depends on
# dfo-prod's state. Set in dfo-dev only.
variable "docs_corpus_promoter_service_account" {
  description = "Email of dfo-prod's docs publisher service account, which reads this bucket to promote a staging corpus version into production. Copied from the dfo-prod website stack's `docs_publisher_service_account` output. Set on the staging tier only; null grants nothing."
  type        = string
  default     = null

  validation {
    condition     = var.docs_corpus_promoter_service_account == null || (var.tier == "staging" && can(regex("^[a-z0-9-]+@[a-z0-9-]+\\.iam\\.gserviceaccount\\.com$", var.docs_corpus_promoter_service_account)))
    error_message = "docs_corpus_promoter_service_account must be null, or a service account email on the staging tier."
  }
}

resource "google_storage_bucket" "docs_corpus" {
  name                        = "${var.namespace}-docs-corpus-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = false
  }



  lifecycle {
    prevent_destroy = true
  }
}

resource "google_storage_bucket_iam_member" "docs_corpus_reader" {
  bucket = google_storage_bucket.docs_corpus.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.website_service.runtime_service_account_email}"
}

resource "google_storage_bucket_iam_member" "docs_corpus_promoter" {
  count = var.docs_corpus_promoter_service_account == null ? 0 : 1

  bucket = google_storage_bucket.docs_corpus.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${var.docs_corpus_promoter_service_account}"
}

output "docs_corpus_bucket_name" {
  description = "Name of the docs corpus bucket. The website reads it as DOCS_BUCKET; dfo-docs' publish workflow writes \"versions/<version>/\" objects and \"current.json\" to it."
  value       = google_storage_bucket.docs_corpus.name
}
