# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the v2 settings of every container in the plan.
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
}

run "render_account_authority" {
  command = plan

  variables {
    datasets_service_token_audience = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
    v2_settings                     = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
  }
}
