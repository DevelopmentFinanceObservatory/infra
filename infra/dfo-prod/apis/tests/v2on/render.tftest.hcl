mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "533754688761" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{},\"takedown_operators\":{\"operators\":\"group:operators@example.invalid\"}}" }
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

# Run with -var-file=v2-on.tfvars. These stand in for the values the owner
# supplies, so the plan shows production with v2 on.
variables {
  token_verify_keys_version         = "1"
  datasets_service_token_audience   = "https://dfo-prod-apis-533754688761.europe-west1.run.app"
  datasets_takedown_image           = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_edge_purge_token_version = "1"
  datasets_edge_purge_zone_id       = "0123456789abcdef0123456789abcdef"
}

run "v2_on" {
  command = plan

  assert {
    condition = (
      length(google_cloud_run_v2_job.datasets_takedown) == 1 &&
      keys(google_cloud_run_v2_job_iam_member.datasets_takedown_operator) == ["operators"] &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "Production with v2 on must plan the takedown Job and the recover and reconcile triggers."
  }
}
