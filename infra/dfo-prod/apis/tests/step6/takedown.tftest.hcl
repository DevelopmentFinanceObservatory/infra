mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "533754688761" }
  }
  mock_data "google_secret_manager_secret_version" {
    defaults = { secret_data = "{\"invokers\":{}}" }
  }
}
mock_provider "time" {}

override_data {
  target = data.google_service_account.apis_deployer
  values = {
    name  = "projects/prod-fin-observatory/serviceAccounts/dfo-apis-deployer@prod-fin-observatory.iam.gserviceaccount.com"
    email = "dfo-apis-deployer@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

override_resource {
  target          = google_service_account.datasets_takedown[0]
  override_during = plan
  values = {
    email  = "dfo-prod-datasets-takedown@prod-fin-observatory.iam.gserviceaccount.com"
    member = "serviceAccount:dfo-prod-datasets-takedown@prod-fin-observatory.iam.gserviceaccount.com"
  }
}

# Every setting off and no owner value, so each run tests the stack from the
# off state whatever env.auto.tfvars holds. A run that needs another value
# sets it.
variables {
  v2_settings = {
    DFO_V2_MOUNT_SERVICE      = "false"
    DFO_V2_MOUNT_DATASETS     = "false"
    DFO_V2_MOUNT_JOBS         = "false"
    DFO_V2_MOUNT_SEARCH       = "false"
    DFO_V2_MOUNT_GRAPH        = "false"
    DFO_V2_MOUNT_COMPONENTS   = "false"
    DFO_V2_COMPONENT_WRITES   = "false"
    DFO_V2_IDENTITY           = "false"
    DFO_V2_KEEPING            = "false"
    DFO_V2_DEFINITION_ROWS    = "false"
    DFO_V2_ANSWER_MEMO        = "false"
    DFO_V2_LIVE_SLOT_PASS     = "false"
    DFO_V2_ANSWER_SHARES      = "false"
    DFO_V2_DAILY_LIMIT_SCALE  = "1"
    DFO_EMIT_V2_PATHS         = "false"
    DFO_TAKEDOWN_COMPONENTS   = "false"
    DFO_SEARCH_CACHE_LAYERS   = "all"
    DFO_ADMISSION             = "modules"
    DATASETS_PRINCIPAL_SOURCE = "secret"
  }
  token_verify_keys_version                      = null
  datasets_service_token_audience                = null
  datasets_takedown_image                        = null
  datasets_takedown_operators                    = []
  datasets_edge_purge_token_version              = null
  datasets_edge_purge_zone_id                    = null
  datasets_recover_schedule_enabled              = false
  datasets_reconcile_slot_holds_schedule_enabled = false
}

run "default_takedown_is_inactive" {
  command = plan

  assert {
    condition = (
      length(google_cloud_run_v2_job.datasets_takedown) == 0 &&
      length(google_secret_manager_secret_iam_member.datasets_edge_purge) == 0 &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_TAKEDOWN_COMPONENTS"] == "false" &&
      !contains(keys(local.maintenance_edge_purge_env), "DFO_EDGE_PURGE_DATASET_FILES")
    )
    error_message = "The production defaults must grant no purge access and leave the takedown Job inactive."
  }

  assert {
    condition = (
      google_secret_manager_secret.datasets_edge_purge[0].secret_id == "dfo-prod-cloudflare-datasets-purge" &&
      local.apis_ingress == "INGRESS_TRAFFIC_ALL" && length(local.public_address_env) == 0 && length(local.api_key_secret_env) == 0 &&
      length(google_logging_project_exclusion.public_query_strings) == 0
    )
    error_message = "Production keeps its purge secret and takes nothing of an address of its own."
  }
}

run "production_takedown_uses_only_the_dedicated_job" {
  command = plan

  variables {
    v2_settings                       = merge(var.v2_settings, { DFO_TAKEDOWN_COMPONENTS = "true" })
    datasets_takedown_image           = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    datasets_takedown_operators       = ["group:operators@example.invalid"]
    datasets_edge_purge_token_version = "8"
    datasets_edge_purge_zone_id       = "00000000000000000000000000000000"
  }

  assert {
    condition = (
      google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].service_account == google_service_account.datasets_takedown[0].email &&
      google_secret_manager_secret_iam_member.datasets_edge_purge[0].member == google_service_account.datasets_takedown[0].member &&
      one([for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env :
        env.value_source[0].secret_key_ref[0].version if env.name == "CLOUDFLARE_PURGE_API_TOKEN"
      ]) == "8"
    )
    error_message = "Only the dedicated Job must run with a pinned purge token."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name => env.value }["GRAPH_RELEASE_URI"] == "gs://${google_storage_bucket.graph_release.name}/" &&
      google_storage_bucket_iam_member.datasets_takedown_graph_release[0].bucket == google_storage_bucket.graph_release.name &&
      google_storage_bucket_iam_member.datasets_takedown_graph_release[0].member == google_service_account.datasets_takedown[0].member
    )
    error_message = "The Job must name the served graph release and be able to read it."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_TAKEDOWN_COMPONENTS"] == "true" &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "true" &&
      !contains([for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name], "CLOUDFLARE_PURGE_API_TOKEN") &&
      length(google_storage_bucket_iam_member.datasets_takedown_objects) == 2
    )
    error_message = "General maintenance must fail in purge preflight, and tombstone access must be bucket-scoped."
  }
}

run "reject_production_takedown_without_token" {
  command = plan

  variables {
    v2_settings                 = merge(var.v2_settings, { DFO_TAKEDOWN_COMPONENTS = "true" })
    datasets_takedown_image     = "example.invalid/dfo-apis@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    datasets_takedown_operators = ["group:operators@example.invalid"]
    datasets_edge_purge_zone_id = "00000000000000000000000000000000"
  }

  expect_failures = [var.v2_settings]
}
