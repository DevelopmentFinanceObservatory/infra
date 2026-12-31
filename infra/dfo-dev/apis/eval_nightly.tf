# The apis repository's nightly eval caller identity. The nightly reads the
# buckets and calls the services eval_reader.tf's account does, and it also
# reads dataset members through /internal/datasets/records/, which the apis
# service opens only to the accounts with the `records` grant
# (principal_accounts.tf in the shared stack names this one for dev). Pull
# request jobs mint eval_reader.tf's account, so the grant names this account
# instead. Writing run records stays with eval_runs.tf's writer.

resource "google_service_account" "apis_eval_nightly" {
  project      = var.project_id
  account_id   = "${var.namespace}-apis-eval-nightly"
  display_name = "dfo-apis nightly eval caller (CI)"
  description  = "Calls the dev apis service for the apis nightly eval, dataset member records included, and reads the buckets it scores against; holds no project roles"
}

# Only the nightly workflow on the apis repository's default branch may
# impersonate the account, as with eval_runs.tf's writer.
resource "google_service_account_iam_member" "apis_eval_nightly_wif" {
  service_account_id = google_service_account.apis_eval_nightly.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/${var.github_wif_pool_id}/attribute.repo_workflow_ref/${var.dfo_apis_repository_id}:DevelopmentFinanceObservatory/apis/.github/workflows/eval-nightly.yml@refs/heads/dev"

  lifecycle {
    # A new repository id or workflow ref replaces the member. Creating the
    # new member first keeps the nightly authenticating through the swap.
    create_before_destroy = true
  }
}

resource "google_storage_bucket_iam_member" "apis_eval_nightly_origin_catalogue_viewer" {
  bucket = google_storage_bucket.origin_catalogue.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.apis_eval_nightly.member
}

resource "google_storage_bucket_iam_member" "apis_eval_nightly_graph_release_viewer" {
  bucket = google_storage_bucket.graph_release.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.apis_eval_nightly.member
}

resource "google_cloud_run_v2_service_iam_member" "apis_eval_nightly_apis_invoker" {
  project  = var.project_id
  location = var.region
  name     = module.apis_service.service_name
  role     = "roles/run.invoker"
  member   = google_service_account.apis_eval_nightly.member
}

resource "google_cloud_run_v2_service_iam_member" "apis_eval_nightly_dc_invoker" {
  project  = var.project_id
  location = var.region
  name     = var.datacommons_service_name
  role     = "roles/run.invoker"
  member   = google_service_account.apis_eval_nightly.member
}

# Minting an ID token through generateIdToken needs
# iam.serviceAccounts.getOpenIdToken on the account itself, which an account
# does not hold on itself by default.
resource "google_service_account_iam_member" "apis_eval_nightly_self_id_token" {
  service_account_id = google_service_account.apis_eval_nightly.name
  role               = "roles/iam.serviceAccountOpenIdTokenCreator"
  member             = google_service_account.apis_eval_nightly.member
}

output "apis_eval_nightly_service_account_email" {
  description = "Email of the apis nightly eval's caller account. The apis repository's nightly workflow impersonates it on `dev` through the `foundation` stack's `workload_identity_provider` output."
  value       = google_service_account.apis_eval_nightly.email
}
