# The sdk repository's end-to-end workflow calls the dev apis service, which
# rejects anonymous requests, with an ID token minted as this account. The
# account reads no bucket and has no project role.

# Copied from ../foundation's `github_repositories["sdk"].id`. The pool admits
# only the ids in that map, so a different value here binds a member no token
# can match.
variable "dfo_sdk_repository_id" {
  description = "Immutable numeric GitHub id of DevelopmentFinanceObservatory/sdk (GET /repos/DevelopmentFinanceObservatory/sdk -> id). Copied from the `foundation` stack's `github_repositories` variable."
  type        = string
  default     = "1428553790"
}

resource "google_service_account" "sdk_e2e" {
  project      = var.project_id
  account_id   = "dfo-dev-sdk-e2e"
  display_name = "dfo sdk end-to-end tests (CI)"
  description  = "Calls dfo-dev-apis for the sdk repository's end-to-end workflow; holds no project roles"
}

# Only a run on the sdk repository's default branch may impersonate the account,
# so a pull request or a feature branch cannot mint a token that reaches the
# service.
resource "google_service_account_iam_member" "sdk_e2e_wif" {
  service_account_id = google_service_account.sdk_e2e.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${var.github_wif_pool_id}/attribute.repo_ref/${var.dfo_sdk_repository_id}:refs/heads/main"

  lifecycle {
    # A new repository id replaces the binding. Creating the new member first
    # keeps the workflow authenticating through the swap.
    create_before_destroy = true
  }
}

resource "google_cloud_run_v2_service_iam_member" "sdk_e2e_apis_invoker" {
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.invoker"
  member   = google_service_account.sdk_e2e.member
}

# The workflow mints its ID token through generateIdToken, which needs
# iam.serviceAccounts.getOpenIdToken on the account itself. An account lacks
# that on itself by default.
resource "google_service_account_iam_member" "sdk_e2e_self_id_token" {
  service_account_id = google_service_account.sdk_e2e.name
  role               = "roles/iam.serviceAccountOpenIdTokenCreator"
  member             = google_service_account.sdk_e2e.member
}
