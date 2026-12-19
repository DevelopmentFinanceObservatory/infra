# Read from env.auto.tfvars and any -var-file the run passes.
variable "v2_settings" {
  type = map(string)
}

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

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/v2-fin-observatory/serviceAccounts/dfo-apis-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

variables {
  platform_psc_service_attachment_uri = "projects/test/regions/northamerica-northeast1/serviceAttachments/test"
  datasets_takedown_image             = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators         = ["group:operators@example.invalid"]
  platform_dns_name                   = "test.northamerica-northeast1.sql.goog"
  token_verify_keys_version           = "7"
  datasets_service_token_audience     = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
  isolated_service_accounts = {
    website = "test-website@v2-fin-observatory.iam.gserviceaccount.com"
    ai      = "test-ai@v2-fin-observatory.iam.gserviceaccount.com"
    replay  = "test-replay@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

run "mount_component_readers" {
  command = plan

  assert {
    condition = (
      local.token_verify_mount["token-verify-keys"].version == "7" &&
      local.token_verify_env.DFO_TOKEN_KEYS_FILE == "/var/run/dfo-tokens/verify-keys.json" &&
      local.token_verify_env.DFO_TOKEN_ISSUER == "https://dfo-v2.tokens.developmentfinance.org" &&
      local.v2_container_env.DFO_V2_MOUNT_COMPONENTS == "true" &&
      local.v2_container_env.DFO_V2_MOUNT_GRAPH == "true"
    )
    error_message = "The API must mount the numbered verifier and both reader groups."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_V2_COMPONENT_WRITES"] == "false" &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "false" &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_TAKEDOWN_COMPONENTS"] == "true" &&
      length(google_secret_manager_secret_iam_member.datasets_edge_purge) == 0 &&
      { for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "false"
    )
    error_message = "The readers overlay must leave writes paused and keep the v2 takedown away from the edge."
  }

  assert {
    condition = (
      local.datasets_grant_accounts.component_accounts == tolist([var.isolated_service_accounts.website]) &&
      local.datasets_grant_accounts.publish == tolist([var.isolated_service_accounts.ai]) &&
      local.datasets_grant_accounts.pin == tolist([var.isolated_service_accounts.website]) &&
      toset(local.datasets_grant_accounts.refresh) == toset([var.isolated_service_accounts.ai, var.isolated_service_accounts.website]) &&
      local.datasets_grant_accounts.verify == tolist([var.isolated_service_accounts.replay]) &&
      length(local.datasets_grant_accounts.share_import) == 0 &&
      local.datasets_principal_env.DATASETS_PRINCIPAL_SOURCE == "secret" &&
      google_secret_manager_secret_iam_member.isolated_website_signing_key[0].member == "serviceAccount:${var.isolated_service_accounts.website}" &&
      length(google_cloud_run_v2_service_iam_member.isolated_service_invoker) == 3
    )
    error_message = "The isolated workload grants must be exact and remain in comparison mode."
  }
}

run "enable_durable_writes" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_V2_COMPONENT_WRITES = "true" })
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value }["DFO_V2_COMPONENT_WRITES"] == "true" &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_V2_COMPONENT_WRITES"] == "true" &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "Enabling writes must keep live work and its recovery enabled."
  }
}

run "refuse_writes_without_account_authority" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_COMPONENT_WRITES = "true" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_cross_environment_account" {
  command = plan

  variables {
    isolated_service_accounts = { website = "dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com" }
  }

  expect_failures = [var.isolated_service_accounts]
}
