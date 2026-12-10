# The apis repository's nightly eval caller identity. The nightly reads what
# eval_reader.tf's account reads and calls the same services, and it posts
# every case with response_options.skip_cache, which the apis service allows
# only for the accounts in SEARCH_SKIP_CACHE_SERVICE_ACCOUNTS. Pull request
# jobs and gate dispatches mint eval_reader.tf's account, so the allowlist
# names this one instead, and only the nightly on dev can skip the caches.
# Writing run records stays with eval_runs.tf's writer, which holds create on
# the bucket and nothing else.

resource "google_service_account" "apis_eval_nightly" {
  project      = var.project_id
  account_id   = "${var.namespace}-apis-eval-nightly"
  display_name = "dfo-apis nightly eval caller (CI)"
  description  = "Calls the dev apis service past its caches for the apis nightly eval and reads the buckets it scores against; holds no project roles"
}

# Only the nightly workflow on the apis repository's default branch may
# impersonate the account, as with eval_runs.tf's writer. A nightly
# dispatched from another branch authenticates as the eval reader and posts
# with the caches on.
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

# The checks read the origin catalogue and the graph release the services
# serve, as eval_reader.tf's account does.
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

# The nightly posts to the dev apis service and its checks read the Data
# Commons service, both with ID tokens minted as this account.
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

# The list is a plain variable because the shared stack has no such account
# in prod, so this check warns at plan time if the two drift apart.
check "apis_eval_nightly_skip_cache_allowlisted" {
  assert {
    condition     = contains(var.search_skip_cache_service_accounts, google_service_account.apis_eval_nightly.email)
    error_message = "search_skip_cache_service_accounts does not list ${google_service_account.apis_eval_nightly.email}, so the search eval nightly's skip_cache posts are refused and the job exits 2."
  }
}

output "apis_eval_nightly_service_account_email" {
  description = "Email of the apis nightly eval's caller account. The apis repository's EVAL_NIGHTLY_SA secret takes this output; the nightly impersonates it on dev through the `foundation` stack's `workload_identity_provider` output."
  value       = google_service_account.apis_eval_nightly.email
}
