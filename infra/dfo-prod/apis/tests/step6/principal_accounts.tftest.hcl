# Read from env.auto.tfvars and any -var-file the run passes.
variable "v2_settings" {
  type = map(string)
}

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
