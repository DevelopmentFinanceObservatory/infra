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
      "sweep", "age-operations", "sweep-export-claims"
    ])
    error_message = "Bootstrap and post-sample cleanup must run without render-ahead."
  }
  assert {
    condition     = !var.allow_unauthenticated && var.search_measurement && !local.v2_on.DFO_V2_ANSWER_MEMO && var.graph_release_serving && google_cloud_run_v2_service.datasets_worker.name == "dfo-v2-datasets-worker" && module.apis_service.service_name == "dfo-v2-apis"
    error_message = "Bootstrap needs the private API, worker and metrics with memo reads disabled."
  }
}

run "worker_retry_with_v1_operations" {
  command = plan
  assert {
    condition     = google_cloud_tasks_queue.datasets_worker.retry_config[0].min_backoff == "1680s" && local.datasets_operation_deadline_seconds == 36000
    error_message = "By default the retry must wait out the lease of a v1 operation."
  }
}

run "worker_retry_without_v1_operations" {
  command = plan
  variables {
    datasets_job_lease_seconds = 120
  }
  assert {
    condition = alltrue([
      for queue in [google_cloud_tasks_queue.datasets_worker, google_cloud_tasks_queue.datasets_worker_background] :
      queue.retry_config[0].min_backoff == "180s" && queue.retry_config[0].max_backoff == "180s" && queue.retry_config[0].max_retry_duration == "360s"
    ])
    error_message = "A 120 s lease must give both queues a 180 s retry."
  }
  assert {
    condition     = local.datasets_operation_deadline_seconds == 33000
    error_message = "The operation deadline must follow the retry."
  }
}

run "worker_retry_rejects_other_leases" {
  command = plan
  variables {
    datasets_job_lease_seconds = 600
  }
  expect_failures = [var.datasets_job_lease_seconds]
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
    v2_settings                          = merge(var.v2_settings, { DFO_V2_ANSWER_MEMO = "true" })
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

run "reject_early_enablement" {
  command = plan
  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_ANSWER_MEMO = "true" })
  }
  expect_failures = [var.v2_settings]
}

run "reject_outside_isolated_project" {
  command = plan
  variables {
    project_id            = "another-project"
    graph_release_enabled = true
    v2_settings           = merge(var.v2_settings, { DFO_V2_ANSWER_MEMO = "true" })
  }
  expect_failures = [var.v2_settings]
}

# consumers.tfvars planned without readonly.tfvars: each consumer mount on
# native data (use_dev_mixer false) must fail the plan on its own, so a mount
# dropped from the guard's list fails its run.

run "reject_consumer_mount_service_without_readonly" {
  command = plan
  variables {
    datasets_recover_schedule_enabled = true
    v2_settings                       = merge(var.v2_settings, { DFO_V2_MOUNT_SERVICE = "true" })
  }
  expect_failures = [output.consumer_mounts]
}

run "reject_consumer_mount_datasets_without_readonly" {
  command = plan
  variables {
    datasets_recover_schedule_enabled = true
    v2_settings                       = merge(var.v2_settings, { DFO_V2_MOUNT_DATASETS = "true" })
  }
  expect_failures = [output.consumer_mounts]
}

run "reject_consumer_mount_jobs_without_readonly" {
  command = plan
  variables {
    datasets_recover_schedule_enabled = true
    v2_settings                       = merge(var.v2_settings, { DFO_V2_MOUNT_JOBS = "true" })
  }
  expect_failures = [output.consumer_mounts]
}

run "reject_consumer_mount_search_without_readonly" {
  command = plan
  variables {
    datasets_recover_schedule_enabled = true
    v2_settings                       = merge(var.v2_settings, { DFO_V2_MOUNT_SEARCH = "true" })
  }
  expect_failures = [output.consumer_mounts]
}

run "reject_consumer_mount_graph_without_readonly" {
  command = plan
  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_MOUNT_GRAPH = "true" })
  }
  expect_failures = [output.consumer_mounts]
}

run "reject_consumer_mount_components_without_readonly" {
  command = plan
  variables {
    token_verify_keys_version = "7"
    v2_settings               = merge(var.v2_settings, { DFO_V2_MOUNT_COMPONENTS = "true" })
  }
  expect_failures = [output.consumer_mounts]
}
