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
  token_signing_key_version           = "3"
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
    condition = (
      data.google_secret_manager_secret.token_signing_key[0].secret_id == "dfo-v2-token-signing-key" &&
      local.token_signing_secret.DFO_TOKEN_SIGNING_KEY.secret_id == data.google_secret_manager_secret.token_signing_key[0].secret_id &&
      local.token_signing_secret.DFO_TOKEN_SIGNING_KEY.version == "3"
    )
    error_message = "The website mounts the signing key the API root creates, at the pinned version."
  }

  # The switch set follows the API overlay's mounts (env.auto.tfvars).
  assert {
    condition     = alltrue(values(var.website_v2))
    error_message = "v2 turns on every website switch."
  }
}

run "refuse_visitor_tokens_without_key_version" {
  command = plan

  variables {
    token_signing_key_version = null
  }

  expect_failures = [var.website_v2]
}

run "nothing_of_the_public_address_by_default" {
  command = plan

  assert {
    condition     = length(local.public_apis_env) == 0 && length(local.public_apis_secret_env) == 0 && length(google_cloud_run_v2_service_iam_member.api_key_introspection_invoker) == 0
    error_message = "The website keeps calling the private API until each setting is given."
  }
}

run "calls_the_api_at_its_own_address" {
  command = plan

  variables {
    search_api_base                = "https://api-trial-services.developmentfinance.org"
    apis_public_address            = true
    apis_id_token_audience         = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
    apis_access_secret_ids         = { client_id = "access-id", client_secret = "access-secret" }
    api_key_introspection_accounts = ["dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"]
    api_keys_upstream_enabled      = true
  }

  assert {
    condition = (
      tomap(local.public_apis_env) == tomap({
        APIS_PUBLIC_ADDRESS            = "true"
        APIS_ID_TOKEN_AUDIENCE         = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
        V2_API_KEYS_UPSTREAM_ENABLED   = "true"
        API_KEY_INTROSPECTION_ACCOUNTS = "dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"
        API_KEY_INTROSPECTION_AUDIENCE = var.website_url
      }) &&
      local.public_apis_secret_env.APIS_ACCESS_CLIENT_SECRET.secret_id == "access-secret" &&
      one(values(google_cloud_run_v2_service_iam_member.api_key_introspection_invoker)).name == "dfo-v2-website"
    )
    error_message = "The site proves itself to the API, passes Access, and answers the API about keys."
  }

  assert {
    condition = length(setsubtract(
      ["SEARCH_API_BASE", "APIS_PUBLIC_ADDRESS", "APIS_ID_TOKEN_AUDIENCE", "APIS_ACCESS_CLIENT_ID", "APIS_ACCESS_CLIENT_SECRET"],
      [for env in google_cloud_run_v2_job.website_library_share_check.template[0].template[0].containers[0].env : env.name],
    )) == 0
    error_message = "The Library share check reaches the API as the service does."
  }
}

run "refuses_a_public_address_that_is_run_app" {
  command = plan

  variables {
    apis_public_address       = true
    api_keys_upstream_enabled = true
  }

  expect_failures = [var.apis_public_address, var.api_keys_upstream_enabled]
}

run "refuses_to_answer_for_keys_without_component_accounts" {
  command = plan

  variables {
    website_v2                     = {}
    api_key_introspection_accounts = ["dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"]
  }

  expect_failures = [var.api_key_introspection_accounts]
}
