# Run records and results pages for the DFO evals. Each run writes its records
# under "<suite>/<run_id>/". The bucket lives here because its first writer is
# the apis repository's nightly eval, whose accounts are in this stack.

# Copied from ../foundation's `github_repositories["evals"].id`. The pool admits
# only the ids in that map, so a different value here binds a member no token
# can match.
variable "dfo_evals_repository_id" {
  description = "Immutable numeric GitHub id of DevelopmentFinanceObservatory/evals (GET /repos/DevelopmentFinanceObservatory/evals -> id). Copied from the `foundation` stack's `github_repositories` variable."
  type        = string
  default     = "1469923689"
}

resource "google_storage_bucket" "eval_runs" {
  name                        = "${var.namespace}-eval-runs-${var.project_id}"
  project                     = var.project_id
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  # No lifecycle_rule: run records outlive Langfuse's retention on purpose, and
  # the results page reads every run it shows history for.
}

output "eval_runs_bucket_name" {
  description = "Name of the eval runs bucket. Run records sit under \"<suite>/<run_id>/\"; the results page under \"site/index.html\"."
  value       = google_storage_bucket.eval_runs.name
}

locals {
  # Object names in IAM conditions carry this prefix ahead of the object path.
  eval_runs_object_prefix = "projects/_/buckets/${google_storage_bucket.eval_runs.name}/objects/"
  eval_runs_page_object   = "site/index.html"
  apis_search_suite       = "apis-search"
}

# The evals repository's workflow reads every run record and writes the results
# page alone.
resource "google_service_account" "evals_runner" {
  project      = var.project_id
  account_id   = "${var.namespace}-evals-runner"
  display_name = "dfo evals results page (CI)"
  description  = "Reads run records and publishes the results page in the eval runs bucket for the evals repository's workflows; holds no project roles"
}

# Only a run on the evals repository's default branch may impersonate the
# account, so a pull request cannot overwrite the published page.
resource "google_service_account_iam_member" "evals_runner_wif" {
  service_account_id = google_service_account.evals_runner.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${var.github_wif_pool_id}/attribute.repo_ref/${var.dfo_evals_repository_id}:refs/heads/dev"

  lifecycle {
    # A new repository id replaces the binding. Creating the new member first
    # keeps the workflow authenticating through the swap.
    create_before_destroy = true
  }
}

resource "google_storage_bucket_iam_member" "evals_runner_eval_runs_viewer" {
  bucket = google_storage_bucket.eval_runs.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.evals_runner.member
}

# Overwriting the page deletes the old object, which needs objectUser. The
# condition keeps the account from altering or deleting a run record.
resource "google_storage_bucket_iam_member" "evals_runner_eval_runs_page_user" {
  bucket = google_storage_bucket.eval_runs.name
  role   = "roles/storage.objectUser"
  member = google_service_account.evals_runner.member

  condition {
    title       = "results-page-only"
    description = "Only the published results page object"
    expression  = "resource.name == \"${local.eval_runs_object_prefix}${local.eval_runs_page_object}\""
  }
}

# Separate from eval_reader.tf's account, which pull request jobs also mint, so
# a pull request cannot write the page or add a run record the page build would
# read.
resource "google_service_account" "apis_eval_writer" {
  project      = var.project_id
  account_id   = "${var.namespace}-apis-eval-writer"
  display_name = "dfo-apis nightly eval run writer (CI)"
  description  = "Writes the apis nightly eval's run records to the eval runs bucket; holds no project roles"
}

# Only the nightly workflow on the apis repository's default branch may
# impersonate the account. The PR eval gate can also be dispatched on dev, so
# the binding uses the workflow file and ref as well as the repository id.
resource "google_service_account_iam_member" "apis_eval_writer_wif" {
  service_account_id = google_service_account.apis_eval_writer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${var.github_wif_pool_id}/attribute.repo_workflow_ref/${var.dfo_apis_repository_id}:DevelopmentFinanceObservatory/apis/.github/workflows/eval-nightly.yml@refs/heads/dev"

  lifecycle {
    # A new repository id or workflow ref replaces the member. Creating the new
    # one first keeps the nightly authenticating through the swap.
    create_before_destroy = true
  }
}

# dfo-evals refuses to overwrite a run, so create under its own suite's prefix
# is all the nightly needs.
resource "google_storage_bucket_iam_member" "apis_eval_writer_eval_runs_creator" {
  bucket = google_storage_bucket.eval_runs.name
  role   = "roles/storage.objectCreator"
  member = google_service_account.apis_eval_writer.member

  condition {
    title       = "apis-search-runs-only"
    description = "Only run records under the apis-search suite"
    expression  = "resource.name.startsWith(\"${local.eval_runs_object_prefix}${local.apis_search_suite}/\")"
  }
}

output "apis_eval_writer_service_account_email" {
  description = "Email of the apis nightly eval's run writer account. The apis repository's nightly workflow impersonates it through the `foundation` stack's `workload_identity_provider` output."
  value       = google_service_account.apis_eval_writer.email
}

# The viewers come from the optional eval_runs_viewers object of the dev apis
# principals secret.
locals {
  eval_runs_viewers = try(local.principals.eval_runs_viewers, {})
}

resource "google_storage_bucket_iam_member" "eval_runs_viewers" {
  for_each = toset(nonsensitive(keys(local.eval_runs_viewers)))
  bucket   = google_storage_bucket.eval_runs.name
  role     = "roles/storage.objectViewer"
  member   = local.eval_runs_viewers[each.key]
}
