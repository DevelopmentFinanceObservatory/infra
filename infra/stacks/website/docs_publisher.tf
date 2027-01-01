# The dev and prod roots link this file. A root that leaves it out keeps the
# bucket and has no publisher.

variable "github_wif_pool_id" {
  description = "Short workload_identity_pool_id of the shared GitHub Actions WIF pool. Copied from the `foundation` stack's `workload_identity_pool_id` output."
  type        = string
  default     = "github-pool"
}

# Copied from ../foundation's `github_repositories["docs"].id`. The pool's
# attribute condition admits only the ids in that map, so a value that disagrees
# with it binds a member no token can match.
variable "dfo_docs_repository_id" {
  description = "Immutable numeric GitHub id of DevelopmentFinanceObservatory/docs (GET /repos/DevelopmentFinanceObservatory/docs -> id). Copied from the `foundation` stack's `github_repositories` variable."
  type        = string
  default     = "1401634043"
}

data "google_project" "this" {
  project_id = var.project_id
}

locals {
  docs_publish_branch = { staging = "dev", production = "main" }[var.tier]
  # Binding on both the Environment and the ref means a push to the branch alone
  # cannot publish, because the job must also pass the Environment's rules in
  # dfo-docs.
  docs_publish_environment = { staging = "corpus-staging", production = "corpus-production" }[var.tier]
}

# Only a run on this tier's branch may impersonate the publisher, so a pull
# request or a feature branch cannot move the pointer.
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

# The publisher needs create, get, list and delete: it prunes old versions and
# overwrites current.json.
resource "google_storage_bucket_iam_member" "docs_corpus_publisher" {
  bucket = google_storage_bucket.docs_corpus.name
  role   = "roles/storage.objectUser"
  member = module.docs_publisher.member
}

output "docs_publisher_service_account" {
  description = "Email of the service account dfo-docs' publish workflow impersonates through Workload Identity Federation."
  value       = module.docs_publisher.email
}
