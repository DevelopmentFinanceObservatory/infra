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

run "website_holds_the_component_account_grant" {
  command = plan

  assert {
    condition = (
      jsondecode(local.datasets_principal_env.DATASETS_PRINCIPAL_ACCOUNTS).share_import == [] &&
      local.datasets_grant_accounts.component_accounts == tolist(["dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com"])
    )
    error_message = "The website must hold the component account grant, and no account the import grant."
  }
}

run "topics_records_has_a_separate_workload_grant" {
  command = plan

  assert {
    condition = (
      toset(jsondecode(local.datasets_principal_env.DATASETS_PRINCIPAL_ACCOUNTS).records) == toset(["dfo-prod-analytics-topic-specs@prod-fin-observatory.iam.gserviceaccount.com"]) &&
      local.datasets_grant_accounts.verify == tolist(["dfo-prod-analytics-replay@prod-fin-observatory.iam.gserviceaccount.com"])
    )
    error_message = "Topics and replay must have separate records and verify accounts."
  }

  assert {
    condition     = google_secret_manager_secret_version.records_principal[0].secret_data_wo_version == local.records_principal_version
    error_message = "The records secret's rotation must follow its write-only version counter."
  }
}

run "refuse_registered_accounts" {
  command = plan

  variables {
    isolated_service_accounts = { website = "dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com" }
  }

  expect_failures = [var.isolated_service_accounts]
}

# Only the private v2 project serves another project's graph.
run "refuse_the_dev_mixer" {
  command = plan

  variables {
    use_dev_mixer = true
  }

  expect_failures = [var.use_dev_mixer]
}
