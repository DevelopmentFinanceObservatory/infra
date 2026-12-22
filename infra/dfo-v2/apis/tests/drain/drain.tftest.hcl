mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "950587840944" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}

mock_provider "time" {}
mock_provider "google" {
  alias = "sql"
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
  datasets_takedown_image             = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators         = ["group:operators@example.invalid"]
  token_verify_keys_version           = "7"
}

run "drain" {
  command = plan
  assert {
    condition     = var.replay_drained && var.use_dev_mixer && !local.v2_on.DFO_V2_ANSWER_MEMO
    error_message = "Drain must leave the memo off and preserve the replay endpoints."
  }
}

# tests/readonly.sh checks that every schedule stays paused in this plan too.
run "drain_with_catalogue_schedule" {
  command = plan
  variables {
    origin_catalogue_schedule_enabled = true
  }
}
