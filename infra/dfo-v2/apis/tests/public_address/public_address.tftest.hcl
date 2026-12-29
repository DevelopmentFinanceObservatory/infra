# The API behind its own load balancer, and its own check of API keys.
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
  datasets_service_token_audience     = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
  platform_psc_service_attachment_uri = "projects/test/regions/northamerica-northeast1/serviceAttachments/test"
  platform_dns_name                   = "test.northamerica-northeast1.sql.goog"
}

run "private_by_default" {
  command = plan

  assert {
    condition     = length(local.public_address_env) == 0 && length(local.api_key_secret_env) == 0 && local.apis_ingress == "INGRESS_TRAFFIC_ALL" && length(google_logging_project_exclusion.public_query_strings) == 0
    error_message = "With neither setting, the API stays private and leaves keys to the website."
  }
}

run "behind_its_own_address" {
  command = plan

  variables {
    public_edge = true
    v2_settings = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
    api_keys = {
      tag_secret_id      = "dfo-v2-website-api-key-tag-secrets"
      tag_secret_version = "1"
      issuer_url         = "https://website.example.org"
    }
  }

  assert {
    condition = (
      tomap(local.public_address_env) == tomap({ DFO_PUBLIC_EDGE = "true", DFO_API_KEY_ISSUER_URL = "https://website.example.org" }) &&
      local.apis_ingress == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" &&
      local.api_key_secret_env.API_KEY_TAG_SECRETS.secret_id == "dfo-v2-website-api-key-tag-secrets" &&
      local.api_key_secret_env.API_KEY_TAG_SECRETS.version == "1"
    )
    error_message = "The API checks callers and keys itself, and refuses its run.app URL."
  }

  assert {
    condition     = strcontains(google_logging_project_exclusion.public_query_strings[0].filter, "httpRequest.requestUrl:\"?\"")
    error_message = "No Cloud Run request line with a query string is stored."
  }
}

run "refuses_the_address_without_account_authority" {
  command = plan

  variables {
    public_edge = true
  }

  expect_failures = [var.public_edge]
}

run "refuses_an_unpinned_key_secret" {
  command = plan

  variables {
    api_keys = {
      tag_secret_id      = "dfo-v2-website-api-key-tag-secrets"
      tag_secret_version = "latest"
      issuer_url         = "https://website.example.org"
    }
  }

  expect_failures = [var.api_keys]
}
