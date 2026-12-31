mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "533754688761" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}
mock_provider "time" {}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/prod-fin-observatory/serviceAccounts/dfo-apis-deployer@prod-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

override_resource {
  target          = google_service_account.datasets_takedown
  override_during = plan
  values = {
    email  = "dfo-prod-datasets-takedown@prod-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-prod-datasets-takedown@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

# Stand-ins for the values the operator supplies.
variables {
  token_verify_keys_version         = "1"
  datasets_takedown_image           = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators       = ["group:operators@example.invalid"]
  datasets_edge_purge_token_version = "8"
  datasets_edge_purge_zone_id       = "00000000000000000000000000000000"
}

run "production_takedown_uses_only_the_dedicated_job" {
  command = plan

  assert {
    condition = (
      google_cloud_run_v2_job.datasets_takedown.template[0].template[0].service_account == google_service_account.datasets_takedown.email &&
      google_secret_manager_secret_iam_member.datasets_edge_purge[0].member == google_service_account.datasets_takedown.member &&
      one([for env in google_cloud_run_v2_job.datasets_takedown.template[0].template[0].containers[0].env :
        env.value_source[0].secret_key_ref[0].version if env.name == "CLOUDFLARE_PURGE_API_TOKEN"
      ]) == "8"
    )
    error_message = "Only the dedicated Job must run with a pinned purge token."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_takedown.template[0].template[0].containers[0].env : env.name => env.value }["GRAPH_RELEASE_URI"] == "gs://${google_storage_bucket.graph_release.name}/" &&
      google_storage_bucket_iam_member.datasets_takedown_graph_release[0].bucket == google_storage_bucket.graph_release.name &&
      google_storage_bucket_iam_member.datasets_takedown_graph_release[0].member == google_service_account.datasets_takedown.member
    )
    error_message = "The Job must name the served graph release and be able to read it."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_TAKEDOWN_COMPONENTS"] == "true" &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "true" &&
      !contains([for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name], "CLOUDFLARE_PURGE_API_TOKEN") &&
      length(google_storage_bucket_iam_member.datasets_takedown_objects) == 2
    )
    error_message = "General maintenance must fail in purge preflight, and tombstone access must be bucket-scoped."
  }
}

run "refuse_production_without_purge_credentials" {
  command = plan

  variables {
    datasets_edge_purge_token_version = null
    datasets_edge_purge_zone_id       = null
  }

  expect_failures = [var.datasets_edge_purge_token_version, var.datasets_edge_purge_zone_id]
}
