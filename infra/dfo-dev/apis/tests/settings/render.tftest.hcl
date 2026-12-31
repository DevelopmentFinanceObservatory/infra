# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the v2 settings of every container in the plan, and checks that
# the API service, worker and maintenance Job carry each setting. The mocked
# secret names a takedown operator, which a plan with takedowns on needs.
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

run "render" {
  command = plan

  assert {
    condition = (
      !contains(keys(local.datasets_grant_accounts), "records") &&
      length(google_secret_manager_secret.records_principal) == 0 &&
      length(local.records_principal_secret_env) == 0
    )
    error_message = "Dev must have no Topics records grant or credential."
  }

  # The service's environment merges this local whole (main.tf); the worker and
  # the maintenance Job render it through their own env blocks.
  assert {
    condition = alltrue(flatten([
      for envs in [
        local.v2_container_env,
        { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value },
        { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value },
      ] : [for name, value in var.v2_settings : lookup(envs, name, null) == value]
    ]))
    error_message = "Every v2 setting must reach the API service, the datasets worker and the maintenance Job with its value."
  }

  # recover names the spend row of a deleted account by a digest under this key.
  assert {
    condition = one([
      for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env :
      env.value_source[0].secret_key_ref[0].secret if env.name == "DFO_CALLER_HMAC_KEY"
    ]) == google_secret_manager_secret.caller_hmac_key.secret_id
    error_message = "The maintenance Job must read the caller key that the API service reads."
  }
}
