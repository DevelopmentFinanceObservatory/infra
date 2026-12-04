# The docs corpus bucket. The dfo-docs repository publishes each corpus
# version under "versions/<version>/" and then overwrites "current.json", a
# small pointer to the live version, as the last step. The website polls the
# pointer and loads the archive it names. No webhook and no secret connect the
# two. A run's identity writes the bucket and the runtime account reads it.
#
# The bucket is dedicated, because GCS has no prefix-scoped IAM. It keeps the
# default seven-day soft delete, so a pruning mistake can be undone. It has no
# lifecycle rule, because an age rule cannot tell the live version from an old
# one and after a quiet quarter would delete the version the pointer names. The
# publish workflow prunes old versions itself and keeps the live and previous
# ones.

# Copied from ../foundation's `workload_identity_pool_id` output, as
# infra/stacks/telemetry/analytics.tf does.
variable "github_wif_pool_id" {
  description = "Short workload_identity_pool_id of the shared GitHub Actions WIF pool. Copied from the `foundation` stack's `workload_identity_pool_id` output."
  type        = string
  default     = "github-pool"
}

# Copied from ../foundation's `github_repositories["docs"].id`. The pool's
# attribute condition admits only the ids in that map, so a value here that
# disagrees with it binds a member no token can match.
variable "dfo_docs_repository_id" {
  description = "Immutable numeric GitHub id of DevelopmentFinanceObservatory/docs (GET /repos/DevelopmentFinanceObservatory/docs -> id). Copied from the `foundation` stack's `github_repositories` variable."
  type        = string
  default     = "1401634043"
}

# dfo-docs promotes the corpus version staging published into production by
# copying it out of the staging bucket, so dfo-prod's publisher reads this
# bucket. A plain value copied from the dfo-prod website stack's
# `docs_publisher_service_account` output, as other cross-stack values are,
# so this plan never depends on dfo-prod's state. Set in dfo-dev only.
variable "docs_corpus_promoter_service_account" {
  description = "Email of dfo-prod's docs publisher service account, which reads this bucket to promote a staging corpus version into production. Copied from the dfo-prod website stack's `docs_publisher_service_account` output. Set on the staging tier only; null grants nothing."
  type        = string
  default     = null

  validation {
    condition     = var.docs_corpus_promoter_service_account == null || (var.tier == "staging" && can(regex("^[a-z0-9-]+@[a-z0-9-]+\\.iam\\.gserviceaccount\\.com$", var.docs_corpus_promoter_service_account)))
    error_message = "docs_corpus_promoter_service_account must be null, or a service account email on the staging tier."
  }
}

data "google_project" "this" {
  project_id = var.project_id
}

locals {
  # The dfo-docs branch whose runs may publish to this environment: dev feeds
  # staging and main feeds production.
  docs_publish_branch = { staging = "dev", production = "main" }[var.tier]
  # The GitHub Environment dfo-docs' publish job declares. Binding on both the
  # Environment and the ref means a push to the branch alone cannot publish,
  # because the job must also pass the Environment's rules in dfo-docs.
  docs_publish_environment = { staging = "corpus-staging", production = "corpus-production" }[var.tier]
}

# GCS bucket names are unique across all of GCP, so the project id in the name
# supplies the uniqueness, as in the ai stack's definition store.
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

# The publisher: dfo-docs' publish workflow. It holds no project role, and its
# one bucket grant is below. Only a run on this tier's branch may impersonate
# it, so a pull request or a feature branch cannot move the pointer. The
# repository entry in ../foundation's `github_repositories` admits the
# repository's tokens to the shared pool.
module "docs_publisher" {
  source = "../../modules/github-deployer"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  pool_id        = var.github_wif_pool_id
  repository     = "DevelopmentFinanceObservatory/docs"
  repository_id  = var.dfo_docs_repository_id

  account_id      = "${var.namespace}-docs-publisher"
  display_name    = "dfo-docs corpus publisher (CI)"
  description     = "Writes the docs corpus bucket for dfo-docs' publish workflow; holds no project roles"
  project_roles   = []
  wif_ref         = "refs/heads/${local.docs_publish_branch}"
  wif_environment = local.docs_publish_environment
}

# The publisher creates versions, prunes old ones and overwrites current.json, which
# needs create, get, list and delete, so it holds roles/storage.objectUser.
resource "google_storage_bucket_iam_member" "docs_corpus_publisher" {
  bucket = google_storage_bucket.docs_corpus.name
  role   = "roles/storage.objectUser"
  member = module.docs_publisher.member
}

# The website reads the pointer and the archive it names.
resource "google_storage_bucket_iam_member" "docs_corpus_reader" {
  bucket = google_storage_bucket.docs_corpus.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.website_service.runtime_service_account_email}"
}

# dfo-docs' promote job, running as dfo-prod's publisher, lists and reads the
# version it copies, so it holds roles/storage.objectViewer and no write role.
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

output "docs_publisher_service_account" {
  description = "Email of the service account dfo-docs' publish workflow impersonates through Workload Identity Federation."
  value       = module.docs_publisher.email
}
