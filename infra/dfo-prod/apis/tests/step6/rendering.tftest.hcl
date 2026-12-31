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

run "production_defaults" {
  command = plan

  assert {
    condition = (
      local.v2_container_env.DFO_EMIT_V2_PATHS == "false" &&
      local.v2_container_env.DFO_ADMISSION == "modules" &&
      var.datasets_service_token_audience == null &&
      local.v2_container_env.DATASETS_PRINCIPAL_SOURCE == "secret" &&
      alltrue([for name, on in local.v2_on : !on])
    )
    error_message = "Production starts with legacy links, module admission, bearer authority and Step 6 groups off."
  }
}

run "share_flags_with_background_renderers" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_EMIT_V2_PATHS = "true", DFO_ADMISSION = "classes" })
  }

  assert {
    condition = alltrue([
      for envs in [
        local.v2_container_env,
        { for env in google_cloud_run_v2_service.datasets_worker.template[0].containers[0].env : env.name => env.value },
        { for env in google_cloud_run_v2_job.datasets_maintenance.template[0].template[0].containers[0].env : env.name => env.value },
      ] : envs.DFO_EMIT_V2_PATHS == "true" && envs.DFO_ADMISSION == "classes"
    ])
    error_message = "The API, datasets worker and maintenance Job must all receive the selected paths and admission mode."
  }
}

run "refuse_singular_admission_mode" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_ADMISSION = "module" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_answer_shares_without_search_mount" {
  command = plan

  variables {
    v2_settings                       = merge(var.v2_settings, { DFO_V2_ANSWER_SHARES = "true", DFO_V2_MOUNT_DATASETS = "true", DFO_V2_KEEPING = "true" })
    datasets_recover_schedule_enabled = true
  }

  expect_failures = [var.v2_settings]
}

run "refuse_answer_shares_without_datasets_mount" {
  command = plan

  variables {
    v2_settings                       = merge(var.v2_settings, { DFO_V2_ANSWER_SHARES = "true", DFO_V2_MOUNT_SEARCH = "true", DFO_V2_KEEPING = "true" })
    datasets_recover_schedule_enabled = true
  }

  expect_failures = [var.v2_settings]
}

run "refuse_answer_shares_without_keeping" {
  command = plan

  variables {
    v2_settings                       = merge(var.v2_settings, { DFO_V2_ANSWER_SHARES = "true", DFO_V2_MOUNT_SEARCH = "true", DFO_V2_MOUNT_DATASETS = "true" })
    datasets_recover_schedule_enabled = true
  }

  expect_failures = [var.v2_settings]
}

run "allow_answer_shares_with_dependencies" {
  command = plan

  variables {
    v2_settings                       = merge(var.v2_settings, { DFO_V2_ANSWER_SHARES = "true", DFO_V2_MOUNT_SEARCH = "true", DFO_V2_MOUNT_DATASETS = "true", DFO_V2_KEEPING = "true" })
    datasets_recover_schedule_enabled = true
  }

  assert {
    condition     = local.v2_on.DFO_V2_ANSWER_SHARES
    error_message = "Answer shares must render once the search and datasets mounts and keeping are on."
  }
}

run "refuse_datasets_mount_without_recover" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_MOUNT_DATASETS = "true" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_jobs_mount_without_recover" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_MOUNT_JOBS = "true" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_keeping_without_recover" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_KEEPING = "true" })
  }

  expect_failures = [var.v2_settings]
}

run "allow_mounts_with_recover" {
  command = plan

  variables {
    v2_settings                       = merge(var.v2_settings, { DFO_V2_MOUNT_DATASETS = "true", DFO_V2_MOUNT_JOBS = "true", DFO_V2_KEEPING = "true" })
    datasets_recover_schedule_enabled = true
  }

  assert {
    condition     = contains(keys(google_cloud_scheduler_job.datasets_maintenance), "recover")
    error_message = "Mounting datasets and jobs and keeping with the recover schedule on must plan the recover trigger."
  }
}

run "refuse_components_without_verifier_keys" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DFO_V2_MOUNT_COMPONENTS = "true" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_account_authority_without_audience" {
  command = plan

  variables {
    v2_settings = merge(var.v2_settings, { DATASETS_PRINCIPAL_SOURCE = "account" })
  }

  expect_failures = [var.v2_settings]
}

run "refuse_cpu_cloud_run_does_not_take" {
  command = plan

  variables {
    apis_cpu = "1000m"
  }

  expect_failures = [var.apis_cpu]
}

run "refuse_memory_above_the_vcpu_bound" {
  command = plan

  variables {
    apis_cpu    = "2"
    apis_memory = "9Gi"
  }

  expect_failures = [var.apis_memory]
}

run "route_notices" {
  command = plan

  variables {
    v1_route_notices = {
      graph  = { deprecated_at = "2026-12-01T00:00:00Z" }
      search = { deprecated_at = "2026-12-01T00:00:00Z", sunset_at = "2027-03-01T00:00:00Z" }
    }
  }

  assert {
    condition     = local.v1_notices_env.V1_ROUTE_NOTICES == "{\"graph\":{\"deprecated_at\":\"2026-12-01T00:00:00Z\"},\"search\":{\"deprecated_at\":\"2026-12-01T00:00:00Z\",\"sunset_at\":\"2027-03-01T00:00:00Z\"}}"
    error_message = "The API must receive each notice, with sunset_at only where one is set."
  }
}

run "refuse_sunset_before_deprecation" {
  command = plan

  variables {
    v1_route_notices = {
      search = { deprecated_at = "2027-03-01T00:00:00Z", sunset_at = "2026-12-01T00:00:00Z" }
    }
  }

  expect_failures = [var.v1_route_notices]
}
