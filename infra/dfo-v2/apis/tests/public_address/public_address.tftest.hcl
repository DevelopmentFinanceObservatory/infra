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

# Known at plan time, so the purge secret's grant can be checked.
override_resource {
  target          = google_service_account.datasets_takedown[0]
  override_during = plan
  values = {
    email  = "dfo-v2-datasets-takedown@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-datasets-takedown@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

variables {
  datasets_service_token_audience     = "https://dfo-v2-apis-950587840944.northamerica-northeast1.run.app"
  platform_psc_service_attachment_uri = "projects/test/regions/northamerica-northeast1/serviceAttachments/test"
  platform_dns_name                   = "test.northamerica-northeast1.sql.goog"
  datasets_takedown_image             = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  datasets_takedown_operators         = ["group:operators@example.invalid"]
}

run "private_by_default" {
  command = plan

  assert {
    condition     = length(local.public_address_env) == 0 && length(local.api_key_secret_env) == 0 && local.apis_ingress == "INGRESS_TRAFFIC_ALL" && length(google_logging_project_exclusion.public_query_strings) == 0
    error_message = "With neither setting, the API stays private and leaves keys to the website."
  }
}

run "query_strings_leave_the_logs_before_the_address_opens" {
  command = plan

  variables {
    exclude_query_string_logs = true
  }

  assert {
    condition = (
      strcontains(google_logging_project_exclusion.public_query_strings[0].filter, "(httpRequest.requestUrl:\"?\" OR httpRequest.referer:\"?\")") &&
      length(local.public_address_env) == 0 && local.apis_ingress == "INGRESS_TRAFFIC_ALL"
    )
    error_message = "The exclusion covers the URL and the referer, and needs no other setting."
  }
}

run "behind_its_own_address" {
  command = plan

  variables {
    public_edge               = true
    exclude_query_string_logs = true
    v2_settings               = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_TAKEDOWN_COMPONENTS = "true" })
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
}

run "a_withdrawal_waits_for_the_purge_token" {
  command = plan

  variables {
    public_edge               = true
    exclude_query_string_logs = true
    v2_settings               = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_TAKEDOWN_COMPONENTS = "true" })
  }

  assert {
    condition = (
      google_secret_manager_secret.datasets_edge_purge[0].secret_id == "dfo-v2-cloudflare-datasets-purge" &&
      { for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "true" &&
      length([for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name if startswith(env.name, "CLOUDFLARE_")]) == 0
    )
    error_message = "The first apply makes the secret, and until a token is set a dataset takedown fails its purge check."
  }
}

run "a_withdrawal_purges_the_address" {
  command = plan

  variables {
    public_edge                       = true
    exclude_query_string_logs         = true
    v2_settings                       = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_TAKEDOWN_COMPONENTS = "true" })
    datasets_edge_purge_token_version = "2"
    datasets_edge_purge_zone_id       = "00000000000000000000000000000000"
  }

  assert {
    condition = (
      google_secret_manager_secret_iam_member.datasets_edge_purge[0].secret_id == "dfo-v2-cloudflare-datasets-purge" &&
      google_secret_manager_secret_iam_member.datasets_edge_purge[0].member == google_service_account.datasets_takedown[0].member &&
      one([for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env :
        "${env.value_source[0].secret_key_ref[0].secret}:${env.value_source[0].secret_key_ref[0].version}" if env.name == "CLOUDFLARE_PURGE_API_TOKEN"
      ]) == "dfo-v2-cloudflare-datasets-purge:2" &&
      { for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name => env.value }["CLOUDFLARE_ZONE_ID"] == "00000000000000000000000000000000"
    )
    error_message = "The takedown Job purges with v2's own token, which only its account reads."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "true" &&
      !contains([for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name], "CLOUDFLARE_PURGE_API_TOKEN")
    )
    error_message = "General maintenance fails its purge check and holds no token."
  }
}

run "refuses_a_purge_token_without_the_address" {
  command = plan

  variables {
    datasets_edge_purge_token_version = "2"
    datasets_edge_purge_zone_id       = "00000000000000000000000000000000"
  }

  expect_failures = [var.public_edge]
}

run "refuses_a_purge_token_without_its_zone" {
  command = plan

  variables {
    public_edge                       = true
    exclude_query_string_logs         = true
    v2_settings                       = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_TAKEDOWN_COMPONENTS = "true" })
    datasets_edge_purge_token_version = "2"
  }

  expect_failures = [var.public_edge]
}

run "refuses_the_address_while_query_strings_are_logged" {
  command = plan

  variables {
    public_edge = true
    v2_settings = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_TAKEDOWN_COMPONENTS = "true" })
  }

  expect_failures = [var.public_edge]
}

run "refuses_the_address_without_account_authority" {
  command = plan

  variables {
    public_edge               = true
    exclude_query_string_logs = true
    v2_settings               = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "secret", DFO_TAKEDOWN_COMPONENTS = "true" })
  }

  expect_failures = [var.public_edge]
}

run "refuses_the_address_while_takedowns_skip_components" {
  command = plan

  variables {
    public_edge               = true
    exclude_query_string_logs = true
    v2_settings               = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account", DFO_TAKEDOWN_COMPONENTS = "false" })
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
