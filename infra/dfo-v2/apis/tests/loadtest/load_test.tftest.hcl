# Plans load-test.tfvars after the overlay the v2 deployment runs with, with
# stand-ins for the operator's values. tests/readonly.sh inspects the API's
# container and holds the plan to the replay's dev grants.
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

# Make the IAM principals visible in the mocked plans.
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

override_resource {
  target          = google_service_account.datasets_takedown[0]
  override_during = plan
  values = {
    name   = "projects/v2-fin-observatory/serviceAccounts/dfo-v2-datasets-takedown@v2-fin-observatory.iam.gserviceaccount.com"
    email  = "dfo-v2-datasets-takedown@v2-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-v2-datasets-takedown@v2-fin-observatory.iam.gserviceaccount.com"
  }
}

# The published pointers and documents live in the bucket.
override_module {
  target = module.graph_document_check
}

run "load_test" {
  command = plan

  variables {
    warm_start_sample_seconds = 60
  }

  assert {
    condition     = google_cloud_scheduler_job.graph_release.paused
    error_message = "The load test must leave the release builder's schedule paused."
  }
}

# The first of the two applies: documents are published before any instance
# waits for them.
run "publish_documents_first" {
  command = plan

  variables {
    warm_before_ready = false
  }

  assert {
    condition     = length(module.graph_document_check) == 1 && !var.warm_before_ready
    error_message = "Publication must plan on its own, with no measured start."
  }
}

run "reject_warm_start_without_a_measured_start" {
  command = plan

  expect_failures = [var.warm_before_ready]
}
