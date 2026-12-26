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

# Every setting off and no owner value, so each run tests the stack from the
# off state whatever env.auto.tfvars holds. A run that needs another value
# sets it.
variables {
  v2_settings = {
    DFO_V2_MOUNT_SERVICE      = "false"
    DFO_V2_MOUNT_DATASETS     = "false"
    DFO_V2_MOUNT_JOBS         = "false"
    DFO_V2_MOUNT_SEARCH       = "false"
    DFO_V2_MOUNT_GRAPH        = "false"
    DFO_V2_MOUNT_COMPONENTS   = "false"
    DFO_V2_COMPONENT_WRITES   = "false"
    DFO_V2_IDENTITY           = "false"
    DFO_V2_KEEPING            = "false"
    DFO_V2_DEFINITION_ROWS    = "false"
    DFO_V2_ANSWER_MEMO        = "false"
    DFO_V2_LIVE_SLOT_PASS     = "false"
    DFO_V2_ANSWER_SHARES      = "false"
    DFO_V2_DAILY_LIMIT_SCALE  = "1"
    DFO_EMIT_V2_PATHS         = "false"
    DFO_TAKEDOWN_COMPONENTS   = "false"
    DFO_SEARCH_CACHE_LAYERS   = "all"
    DFO_ADMISSION             = "modules"
    DATASETS_PRINCIPAL_SOURCE = "secret"
  }
  token_verify_keys_version                      = null
  datasets_service_token_audience                = null
  datasets_takedown_image                        = null
  datasets_takedown_operators                    = []
  datasets_edge_purge_token_version              = null
  datasets_edge_purge_zone_id                    = null
  datasets_recover_schedule_enabled              = false
  datasets_reconcile_slot_holds_schedule_enabled = false
}

run "website_workload_cannot_import_legacy_shares" {
  command = plan

  variables {
    datasets_service_token_audience = "https://dfo-prod-apis-533754688761.europe-west1.run.app"
    v2_settings                     = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
  }

  assert {
    condition = (
      jsondecode(local.datasets_principal_env.DATASETS_PRINCIPAL_ACCOUNTS).share_import == [] &&
      local.datasets_grant_accounts.component_accounts == tolist(["dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com"])
    )
    error_message = "Account authority must allow website component account operations without a legacy import grant."
  }
}

run "topics_records_has_a_separate_workload_grant" {
  command = plan

  variables {
    datasets_service_token_audience = "https://dfo-prod-apis-533754688761.europe-west1.run.app"
    v2_settings                     = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
  }

  assert {
    condition = (
      toset(jsondecode(local.datasets_principal_env.DATASETS_PRINCIPAL_ACCOUNTS).records) == toset(["dfo-prod-analytics-topic-specs@prod-fin-observatory.iam.gserviceaccount.com"]) &&
      local.datasets_grant_accounts.verify == tolist(["dfo-prod-analytics-replay@prod-fin-observatory.iam.gserviceaccount.com"])
    )
    error_message = "Topics and replay must have separate records and verify accounts."
  }

  assert {
    condition = (
      local.records_principal_secret_env.RECORDS_PRINCIPAL.secret_id == "dfo-prod-records-principal" &&
      google_secret_manager_secret_version.records_principal[0].secret_data_wo_version == local.records_principal_version
    )
    error_message = "The API must mount the dedicated records secret and manage rotation with a write-only version counter."
  }
}

run "refuse_components_without_verifier" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_MOUNT_COMPONENTS = "true" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_registered_accounts" {
  command = plan

  variables {
    isolated_service_accounts = { website = "dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com" }
  }

  expect_failures = [var.isolated_service_accounts]
}

# Only the private v2 project mounts components beside another project's graph.
run "refuse_components_on_the_dev_mixer" {
  command = plan

  variables {
    use_dev_mixer             = true
    token_verify_keys_version = "7"
    v2_settings               = merge(var.v2_settings, { DFO_V2_MOUNT_COMPONENTS = "true" })
  }

  expect_failures = [var.use_dev_mixer]
}
