mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "111111111111" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{},\"takedown_operators\":{\"operators\":\"group:operators@example.invalid\"}}" }
  }
}
mock_provider "time" {}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/dev-fin-observatory/serviceAccounts/dfo-apis-deployer@dev-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@dev-fin-observatory.iam.gserviceaccount.com"
  }
}

# Run with -var-file=v2-on.tfvars. These stand in for the values the owner
# supplies, so the plan shows dev with v2 on.
variables {
  token_verify_keys_version       = "1"
  datasets_service_token_audience = "https://dfo-dev-apis-zms5lj4zhq-nn.a.run.app"
  datasets_takedown_image         = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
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
    error_message = "Dev with v2 on must plan the takedown Job and the recover and reconcile triggers."
  }
}
