# Plans the root with mocked providers so scripts/apis-settings-parity.test.sh
# can compare the v2 settings of every container in the plan.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "111111111111" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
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
}
