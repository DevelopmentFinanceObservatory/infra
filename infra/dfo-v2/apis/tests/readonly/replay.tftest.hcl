# Read from env.auto.tfvars and any -var-file the run passes.
variable "v2_settings" {
  type = map(string)
}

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
}

# Known at plan time, so the mocked plans show the IAM principals.
override_resource {
  target          = module.apis_service.google_service_account.runtime
  override_during = plan
  values = {
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

override_resource {
  target          = google_service_account.datasets_worker
  override_during = plan
  values = {
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-datasets-worker-run@v2-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-v2-datasets-worker-run@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-datasets-worker-run@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

override_resource {
  target          = google_service_account.origin_catalogue_job
  override_during = plan
  values = {
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-origin-catalogue-job@v2-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-v2-origin-catalogue-job@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-origin-catalogue-job@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

override_resource {
  target          = google_service_account.graph_release_job
  override_during = plan
  values = {
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-graph-release-job@v2-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-v2-graph-release-job@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-graph-release-job@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

override_resource {
  target          = google_service_account.search_catalogue_job
  override_during = plan
  values = {
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-search-catalogue-job@v2-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-v2-search-catalogue-job@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-search-catalogue-job@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

run "readonly" {
  command = plan
  assert {
    condition     = var.use_dev_mixer && !local.v2_on.DFO_V2_ANSWER_MEMO && !var.allow_unauthenticated
    error_message = "The replay must start private with the dev mixer enabled and memo disabled."
  }
}

run "readonly_memo" {
  command = plan
  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_ANSWER_MEMO = "true" })
  }
}

run "reject_graph_release_enabled" {
  command = plan
  variables {
    graph_release_enabled = true
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_search_catalogue_tick" {
  command = plan
  variables {
    search_catalogue_tick = true
  }
  expect_failures = [var.search_catalogue_tick]
}

run "reject_allow_unauthenticated" {
  command = plan
  variables {
    allow_unauthenticated = true
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_project_id" {
  command = plan
  variables {
    project_id = "another-project"
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_datasets_sdmx_base_url" {
  command = plan
  variables {
    datasets_sdmx_base_url = "https://other.invalid/core/api"
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_document_publication" {
  override_module {
    target = module.graph_document_check
  }
  command = plan
  variables {
    graph_publish_documents = true
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_another_mixer" {
  command = plan
  variables {
    datacommons_service_name = "dfo-v2-dc-datacommons-service"
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_v2_spanner_database" {
  command = plan
  variables {
    dc_spanner_instance_id = "dfo-v2-dc-instance"
    dc_spanner_database_id = "dfo-v2-dc-db"
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_another_bigquery_connection" {
  command = plan
  variables {
    dc_spanner_connection_id = "dfo_v2_dc_spanner_connection"
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_incompatible_declarations" {
  command = plan
  variables {
    graph_release_withhold_datasets = ["IATI"]
  }
  expect_failures = [var.use_dev_mixer]
}

run "reject_drain_with_memo" {
  command = plan
  variables {
    replay_drained                = true
    datasets_worker_min_instances = 0
    v2_settings                   = merge(var.v2_settings, { DFO_V2_ANSWER_MEMO = "true" })
  }
  expect_failures = [var.replay_drained]
}
