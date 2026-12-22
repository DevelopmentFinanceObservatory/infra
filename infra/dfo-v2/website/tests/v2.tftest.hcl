mock_provider "google" {
  mock_data "google_service_account" {
    defaults = {
      email = "dfo-website-deployer@v2-fin-observatory.iam.gserviceaccount.com"
      name  = "projects/v2-fin-observatory/serviceAccounts/dfo-website-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    }
  }
}

mock_provider "google" {
  alias = "sql"
}

mock_provider "time" {}

override_data {
  target = module.testers.data.google_secret_manager_secret_version.this
  values = { secret_data = "{\"invokers\":{\"testers\":\"group:v2-testers@example.org\"}}" }
}

# Known at plan time, so tests/v2.sh can find this account's grants.
override_resource {
  target          = module.website_service.google_service_account.runtime
  override_during = plan
  values = {
    email  = "dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

variables {
  platform_psc_service_attachment_uri = "projects/test/regions/northamerica-northeast1/serviceAttachments/test"
  platform_dns_name                   = "test.northamerica-northeast1.sql.goog"
}

run "private_service_without_extras" {
  command = plan

  assert {
    condition = (
      module.website_service.service_name == "dfo-v2-website" &&
      google_sql_database.website.name == "website" &&
      google_sql_database.website.instance == "dfo-v2-platform-postgres" &&
      google_cloud_run_v2_job.website_migrate.name == "dfo-v2-website-migrate" &&
      length(data.google_secret_manager_secret.sign_in) == 0 &&
      length(google_storage_bucket_iam_member.docs_corpus_promoter) == 0 &&
      length(google_cloud_run_v2_job.website_export) == 0 &&
      length(local.alert_notification_channels) == 0
    )
    error_message = "v2 runs one website service and its migrate Job on the v2 instance's website database, with no sign-in provider, promoter, export Job or alert channel."
  }

  assert {
    condition = (
      google_cloud_run_v2_service_iam_member.website_tester_invoker["testers"].role == "roles/run.invoker" &&
      google_cloud_run_v2_service_iam_member.website_tester_viewer["testers"].role == "roles/run.viewer" &&
      google_artifact_registry_repository_iam_member.website_deployer_writer.member == "serviceAccount:dfo-website-deployer@v2-fin-observatory.iam.gserviceaccount.com"
    )
    error_message = "The API's invokers reach the service through the proxy, and only the website deployer writes its images."
  }

  assert {
    condition     = length(data.google_secret_manager_secret.token_signing_key) == 0 && !contains(keys(local.token_signing_secret), "DFO_TOKEN_SIGNING_KEY")
    error_message = "With no version pinned the website reads no signing key."
  }

  # The switch set follows the API overlay's mounts (env.auto.tfvars).
  assert {
    condition = { for name, on in var.website_v2 : name => on if on } == {
      versions_enabled    = true
      search_enabled      = true
      studio_seed_enabled = true
    }
    error_message = "v2 turns on the versions, search and Studio seed switches and no other."
  }
}

run "signing_key_is_the_api_roots" {
  command = plan

  variables {
    token_signing_key_version = "3"
  }

  assert {
    condition     = local.token_signing_secret.DFO_TOKEN_SIGNING_KEY.secret_id == data.google_secret_manager_secret.token_signing_key[0].secret_id && data.google_secret_manager_secret.token_signing_key[0].secret_id == "dfo-v2-token-signing-key"
    error_message = "The website mounts the signing key the API root creates."
  }
}
