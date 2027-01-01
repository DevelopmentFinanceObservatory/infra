# scripts/apis-settings-parity.test.sh reads this plan.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "950587840944" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}
mock_provider "google" {
  alias = "sql"
}
mock_provider "time" {}

# Read from env.auto.tfvars.
variable "v2_settings" {
  type = map(string)
}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/v2-fin-observatory/serviceAccounts/dfo-apis-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

variables {
  platform_psc_service_attachment_uri = "projects/test/regions/northamerica-northeast1/serviceAttachments/test"
  platform_dns_name                   = "test.northamerica-northeast1.sql.goog"
}

run "render" {
  command = plan

  # The service's environment merges this local whole (main.tf).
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

  assert {
    condition     = contains(google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env[*].name, "DFO_CALLER_HMAC_KEY")
    error_message = "Without the caller key, recover leaves the spend rows of a deleted account."
  }
}

run "render_account_authority" {
  command = plan

  variables {
    datasets_service_token_audience = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
    v2_settings                     = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
  }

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
}
