# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the /v2 settings and first-party accounts of every container in
# the plan, and checks that the API service, worker and maintenance Job carry
# them.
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

# Stand-ins for the values the operator supplies.
variables {
  token_verify_keys_version         = "1"
  datasets_takedown_image           = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators       = ["group:operators@example.invalid"]
  datasets_edge_purge_token_version = "8"
  datasets_edge_purge_zone_id       = "00000000000000000000000000000000"
}

run "render" {
  command = plan

  assert {
    condition = (
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "Production must plan the recover and reconcile triggers."
  }

  # The service's environment merges this local whole (main.tf); the worker and
  # the maintenance Job render it through their own env blocks.
  assert {
    condition = alltrue(flatten([
      for envs in [
        local.v2_container_env,
        { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value },
        { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value },
        ] : [
        for name, value in { DFO_TAKEDOWN_COMPONENTS = "true", DFO_V2_DAILY_LIMIT_SCALE = "1", DATASETS_SERVICE_TOKEN_AUDIENCE = var.datasets_service_token_audience } :
        lookup(envs, name, null) == value
      ]
    ]))
    error_message = "Component takedown, the daily limit scale and the token audience must reach the API service, the datasets worker and the maintenance Job."
  }
}
