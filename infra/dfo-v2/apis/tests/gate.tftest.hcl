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

run "placeholder" {
  command = plan
  assert {
    condition     = alltrue([for job in google_cloud_scheduler_job.datasets_maintenance : job.paused])
    error_message = "The bootstrap image cannot run datasets-maintenance."
  }
}

run "bootstrap" {
  variables {
    datasets_maintenance_bootstrap_image = "example.invalid/apis:deployed"
  }
  command = plan
  assert {
    condition     = google_cloud_scheduler_job.graph_release.paused && google_cloud_scheduler_job.origin_catalogue.paused && google_cloud_scheduler_job.search_catalogue[0].paused
    error_message = "Publication must start paused."
  }
  assert {
    condition = toset([for task, job in google_cloud_scheduler_job.datasets_maintenance : task if !job.paused]) == toset([
      "sweep", "age-operations", "reconcile-slot-holds", "sweep-export-claims", "recover"
    ])
    error_message = "Bootstrap and post-sample cleanup must run without render-ahead."
  }
  assert {
    condition     = !var.allow_unauthenticated && var.search_measurement && var.graph_release_serving && google_cloud_run_v2_service.datasets_worker.name == "dfo-v2-datasets-worker" && module.apis_service.service_name == "dfo-v2-apis"
    error_message = "Bootstrap needs the private API, worker and metrics."
  }
}

run "origin_catalogue_schedule" {
  variables {
    datasets_maintenance_bootstrap_image = "example.invalid/apis:deployed"
    origin_catalogue_schedule_enabled    = true
  }
  command = plan
  assert {
    condition     = !google_cloud_scheduler_job.origin_catalogue.paused
    error_message = "The switch must run the origin catalogue schedule."
  }
  assert {
    condition     = google_cloud_scheduler_job.graph_release.paused && google_cloud_scheduler_job.search_catalogue[0].paused && google_cloud_scheduler_job.datasets_maintenance["render-ahead"].paused
    error_message = "The switch must leave the graph release, search catalogue and render-ahead schedules paused."
  }
}

run "measurement" {
  command = plan
  variables {
    datasets_maintenance_bootstrap_image = "example.invalid/apis:deployed"
    graph_release_enabled                = true
    search_catalogue_tick                = false
  }
  assert {
    condition     = !google_cloud_scheduler_job.graph_release.paused && !google_cloud_scheduler_job.origin_catalogue.paused && length(google_cloud_scheduler_job.search_catalogue) == 0 && alltrue([for job in google_cloud_scheduler_job.datasets_maintenance : !job.paused])
    error_message = "Only the graph builder runs the search catalogue during the weekly sample."
  }
  assert {
    condition     = google_cloud_run_v2_service_iam_member.apis_deployer_invoker.role == "roles/run.invoker" && google_service_account_iam_member.apis_deployer_self_id_token.role == "roles/iam.serviceAccountOpenIdTokenCreator"
    error_message = "The deployer needs to probe the private API."
  }
}

# consumers.tfvars planned without readonly.tfvars, on native data.
run "reject_consumer_origin_without_readonly" {
  command = plan
  variables {
    dfo_cors_origins = "https://dfo-v2-website-950587840944.northamerica-northeast1.run.app"
  }
  expect_failures = [output.consumer_origins]
}
