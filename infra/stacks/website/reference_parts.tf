# The stored-reference collector (dfo-website's
# `node dist/collect-identity-references.cjs`) runs as an execution of the
# Library share check Job and writes its part as the runtime account. The
# account creates objects under this prefix of the Datasets working bucket
# (the dcp stack) and nowhere else, and cannot read, list, overwrite or delete
# them. The bucket deletes each part after 30 days.
locals {
  reference_parts_bucket = "${var.project_id}-datasets-working"
  reference_parts_prefix = "website-identity-references/"
}

resource "google_storage_bucket_iam_member" "website_reference_parts_creator" {
  bucket = local.reference_parts_bucket
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${module.website_service.runtime_service_account_email}"

  condition {
    title       = "website-reference-parts-only"
    description = "Only the website's parts of an identity snapshot"
    expression  = "resource.name.startsWith(\"projects/_/buckets/${local.reference_parts_bucket}/objects/${local.reference_parts_prefix}\")"
  }
}
