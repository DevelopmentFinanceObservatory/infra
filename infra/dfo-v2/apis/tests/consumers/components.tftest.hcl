# Plans the overlay the v2 deployment runs with, consumers.tfvars after
# readonly.tfvars, with stand-ins for the operator's three values.
# tests/readonly.sh also holds this plan to the read-only replay's dev grants.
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

run "consumers" {
  command = plan

  assert {
    condition = (
      var.use_dev_mixer &&
      toset(output.consumer_mounts) == toset([for name in local.v2_flag_settings : name if startswith(name, "DFO_V2_MOUNT_")]) &&
      local.token_verify_mount["token-verify-keys"].version == "7" &&
      local.token_verify_env.DFO_TOKEN_KEYS_FILE == "/var/run/dfo-tokens/verify-keys.json" &&
      local.token_verify_env.DFO_TOKEN_ISSUER == "https://dfo-v2.tokens.developmentfinance.org"
    )
    error_message = "The API must mount every /v2 route group and the numbered verifier while it reads the dev mixer."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value }["DFO_V2_COMPONENT_WRITES"] == "true" &&
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_V2_COMPONENT_WRITES"] == "true" &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "Component writes must keep live work and its recovery enabled."
  }

  assert {
    condition = (
      { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "false" &&
      length(google_secret_manager_secret_iam_member.datasets_edge_purge) == 0 &&
      { for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name => env.value }["DFO_EDGE_PURGE_DATASET_FILES"] == "false" &&
      length([for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name if startswith(env.name, "CLOUDFLARE_")]) == 0 &&
      { for env in google_cloud_run_v2_job.datasets_takedown[0].template[0].template[0].containers[0].env : env.name => env.value }["DFO_TAKEDOWN_COMPONENTS"] == "true" &&
      toset(keys(google_storage_bucket_iam_member.datasets_takedown_objects)) == toset(["v2-fin-observatory-datasets-working", "v2-fin-observatory-datasets-pinned"])
    )
    error_message = "The takedown Job must replace objects in the v2 buckets alone and stay away from the edge."
  }

  assert {
    condition = (
      local.datasets_principal_env.DATASETS_PRINCIPAL_SOURCE == "account" &&
      local.datasets_grant_accounts.component_accounts == tolist(["dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"]) &&
      local.datasets_grant_accounts.publish == tolist(["dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com"]) &&
      local.datasets_grant_accounts.pin == tolist(["dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"]) &&
      toset(local.datasets_grant_accounts.refresh) == toset(["dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com", "dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"]) &&
      length(local.datasets_grant_accounts.verify) == 0 &&
      !contains(keys(local.datasets_grant_accounts), "records") &&
      length(google_secret_manager_secret.records_principal) == 0 &&
      length(local.records_principal_secret_env) == 0 &&
      length(local.datasets_grant_accounts.share_import) == 0
    )
    error_message = "Account authority must give each v2 workload its exact grants."
  }

  assert {
    condition     = length(google_storage_bucket_iam_member.datasets_backfill_ai_frames_viewer) == 0
    error_message = "The overlay must leave the frame bucket grant off."
  }

  # ../ai and ../website own these bindings.
  assert {
    condition     = length(google_cloud_run_v2_service_iam_member.isolated_service_invoker) == 0
    error_message = "Registering the ai and website accounts must plan no second copy of their invoker grants."
  }
}

# The dev mixer, the workload accounts and the /v2 mounts all require a private
# API, and accept one behind its own address.
run "behind_its_own_address" {
  command = plan

  variables {
    public_edge               = true
    exclude_query_string_logs = true
  }

  assert {
    condition     = var.use_dev_mixer && !var.allow_unauthenticated && local.apis_ingress == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
    error_message = "The deployed overlays must accept public_edge."
  }
}

# The undo of the apply that turns components on.
run "writes_off" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_COMPONENT_WRITES = "false" })
  }

  assert {
    condition = (
      contains(output.consumer_mounts, "DFO_V2_MOUNT_COMPONENTS") &&
      length(google_cloud_run_v2_job.datasets_takedown) == 1 &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover") &&
      contains(keys(google_cloud_scheduler_job.datasets_maintenance), "reconcile-slot-holds")
    )
    error_message = "Turning component writes off must keep the readers, the takedown Job and both schedules."
  }
}

run "replay_account_invoker" {
  command = plan

  variables {
    isolated_service_accounts = {
      website = "dfo-v2-website-run@v2-fin-observatory.iam.gserviceaccount.com"
      ai      = "dfo-v2-ai-run@v2-fin-observatory.iam.gserviceaccount.com"
      replay  = "test-replay@v2-fin-observatory.iam.gserviceaccount.com"
    }
  }

  assert {
    condition = (
      toset(keys(google_cloud_run_v2_service_iam_member.isolated_service_invoker)) == toset([var.isolated_service_accounts.replay]) &&
      local.datasets_grant_accounts.verify == tolist([var.isolated_service_accounts.replay])
    )
    error_message = "The replay account, which no other v2 root holds, gets its invoker grant here."
  }
}

run "reject_components_without_verifier" {
  command = plan

  variables {
    token_verify_keys_version = null
  }

  expect_failures = [var.v2_settings]
}

run "reject_takedown_without_image" {
  command = plan

  variables {
    datasets_takedown_image = null
  }

  expect_failures = [var.v2_settings]
}

run "reject_takedown_without_operators" {
  command = plan

  variables {
    datasets_takedown_operators = []
  }

  expect_failures = [var.v2_settings]
}

run "reject_writes_without_website_account" {
  command = plan

  variables {
    isolated_service_accounts = {}
  }

  expect_failures = [var.v2_settings]
}

run "reject_writes_without_account_authority" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "secret" })
  }

  expect_failures = [var.v2_settings]
}

run "reject_cross_environment_account" {
  command = plan

  variables {
    isolated_service_accounts = { website = "dfo-prod-website-run@prod-fin-observatory.iam.gserviceaccount.com" }
  }

  expect_failures = [var.isolated_service_accounts]
}

run "reject_public_api" {
  command = plan

  variables {
    allow_unauthenticated = true
  }

  expect_failures = [var.use_dev_mixer, var.isolated_service_accounts]
}

run "ai_frames_grant" {
  command = plan

  variables {
    datasets_backfill_reads_ai_frames = true
  }

  assert {
    condition = (
      google_storage_bucket_iam_member.datasets_backfill_ai_frames_viewer[0].bucket == "v2-fin-observatory-ai-materialisation-store" &&
      google_storage_bucket_iam_member.datasets_backfill_ai_frames_viewer[0].role == "roles/storage.objectViewer" &&
      google_storage_bucket_iam_member.datasets_backfill_ai_frames_viewer[0].member == "serviceAccount:dfo-v2-apis-run@v2-fin-observatory.iam.gserviceaccount.com"
    )
    error_message = "The API's runtime account must only read ../ai's frame bucket, in the v2 project."
  }
}
